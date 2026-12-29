import XCTest
@testable import RideCore

/// Ride trace v1, the bike's per-moment readings for the post-ride charts (shared contract with the bike's RideTrace.java).
final class TraceCodecTests: HomeTestCase {
    private func json(_ text: String) throws -> RideTrace { try TraceCodec.decodeJSON(Data(text.utf8)) }

    // MARK: Decoding

    func testDeltasAccumulateAndNullsAreMissingNotZero() throws {
        let t = try json(#"{"v":1,"step":5,"n":6,"durationMs":30000,"w":[100,5,null,-10,null,20]}"#)
        XCTAssertEqual(t.step, 5)
        XCTAssertEqual(t.count, 6)
        XCTAssertEqual(t.durationMs, 30_000)
        // A null leaves the running value alone: the next delta adds to the last present reading.
        XCTAssertEqual(t.power, [100, 105, nil, 95, nil, 115])
        XCTAssertEqual(t.runs(.power).map { $0.map(\.value) }, [[100, 105], [95], [115]])
    }

    func testShortArraysLeaveTheRestMissingAndLongArraysAreCut() throws {
        let t = try json(#"{"v":1,"step":10,"n":4,"durationMs":40000,"rpm":[80,2],"res":[30,1,1,1,1,1,1]}"#)
        XCTAssertEqual(t.cadence, [80, 82, nil, nil])
        XCTAssertEqual(t.resistance, [30, 31, 32, 33])
    }

    func testMissingNullAndEmptyChannelsAreWhollyMissing() throws {
        let t = try json(#"{"v":1,"step":5,"n":3,"durationMs":15000,"w":null,"rpm":[],"res":[null,null]}"#)
        for channel in RideTrace.Channel.allCases {
            XCTAssertEqual(t[channel], [nil, nil, nil], "\(channel)")
            XCTAssertFalse(t.has(channel))
            XCTAssertNil(t.stats(channel))
            XCTAssertTrue(t.runs(channel).isEmpty)
        }
        XCTAssertNil(t.effortScore)
    }

    func testOnlyVersionOneIsRead() {
        XCTAssertThrowsError(try json(#"{"v":2,"step":5,"n":0,"durationMs":0}"#)) {
            XCTAssertEqual($0 as? TraceCodec.Failure, .unsupportedVersion(2))
        }
        XCTAssertThrowsError(try json(#"{"step":5,"n":0}"#)) { XCTAssertEqual($0 as? TraceCodec.Failure, .unsupportedVersion(nil)) }
        XCTAssertThrowsError(try json(#"{"v":1,"step":0,"n":3}"#)) { XCTAssertEqual($0 as? TraceCodec.Failure, .invalid("step")) }
        XCTAssertThrowsError(try json(#"{"v":1,"step":5,"n":-1}"#)) { XCTAssertEqual($0 as? TraceCodec.Failure, .invalid("n")) }
        XCTAssertThrowsError(try json("[1,2,3]")) { XCTAssertEqual($0 as? TraceCodec.Failure, .notJSON) }
        XCTAssertThrowsError(try TraceCodec.decode(Data("not deflate at all".utf8)))
        XCTAssertThrowsError(try TraceCodec.decode(Data())) { XCTAssertEqual($0 as? TraceCodec.Failure, .notCompressed) }
    }

    func testUnknownKeysAndMarkKindsAreIgnoredAndMarksAreOrdered() throws {
        let t = try json(#"""
        {"v":1,"step":5,"n":200,"durationMs":1000000,"newChannel":[1,2,3],
         "marks":[{"t":900,"k":"segment","mode":"watch","title":"Watching Hulu"},{"t":610,"k":"pause","d":95},
                  {"t":0,"k":"segment","mode":"free","title":"Free ride"},{"t":700,"k":"sprint"},{"k":"pause"}]}
        """#)
        XCTAssertEqual(t.marks, [.init(second: 0, kind: .segment(mode: "free", title: "Free ride")),
                                 .init(second: 610, kind: .pause(seconds: 95)),
                                 .init(second: 900, kind: .segment(mode: "watch", title: "Watching Hulu"))])
        XCTAssertEqual(t.segments, [.init(start: 0, end: 900, mode: "free", title: "Free ride"),
                                    .init(start: 900, end: 1000, mode: "watch", title: "Watching Hulu")])
        XCTAssertEqual(t.pauses.map(\.second), [610])
        XCTAssertEqual(t.pauses.map(\.seconds), [95])
    }

    /// Bytes from a standard raw-DEFLATE encoder (Python zlib, wbits -15; the bike's Deflater(…, nowrap: true) writes the same).
    func testInflatesStandardRawDeflate() throws {
        let b64 = "HY1BDoIwEEWvYv56TNpqE9MDuOMEhAUJgxKgmHaqRsLdHVi+9/+fWfFGsIQs/ELwhIhwJXQltTIsscqa3owxhA9CbZ0hT7FME52dbwjPpPZgezHk1MxtGnVUrxAEnY0IyPyYOQo0XTpW0SdmJRlk2vGueEqDRpte+C2Rq/Z7PCb0RUrS0ordbNsf"
        let t = try TraceCodec.decode(Data(base64Encoded: b64)!)
        XCTAssertEqual(t.power, [120, 125, nil, 100])
        XCTAssertEqual(t.heart, [nil, 130, 132, nil])
        XCTAssertEqual(t.zoneMax, 180)
        XCTAssertNil(t.zoneMs)
        XCTAssertEqual(t.marks, [.init(second: 0, kind: .segment(mode: "free", title: "Free ride"))])
    }

    func testRoundTripThroughRawDeflate() throws {
        let trace = RideTrace(step: 5, count: 6, durationMs: 28_000, power: [150, 152, nil, 140, 160, nil],
                              powerMax: [190, 200, nil, 150, 210, nil], cadence: [82, nil, nil, 80, 85, 90],
                              resistance: [35, 35, 36, 40, 40, 40], heart: [],
                              marks: [.init(second: 0, kind: .segment(mode: "free", title: "Free ride")), .init(second: 12, kind: .pause(seconds: 40))],
                              zoneMax: 182, zoneMs: [1000, 2000, 3000, 4000, 5000])
        let bytes = try TraceCodec.encode(trace)
        XCTAssertNotEqual(bytes.first, 0x78, "raw deflate has no zlib header")
        XCTAssertEqual(try TraceCodec.decode(bytes), trace)
        XCTAssertEqual(TraceCodec.deltas([150, 152, nil, 140, nil, nil]), [150, 2, nil, -12])
    }

    // MARK: Stats, zones and effort

    func testChannelStatsUseOnlyPresentPointsAndPowerMaxUsesThePeaks() throws {
        let t = RideTrace(step: 5, count: 4, durationMs: 20_000, power: [100, nil, 200, 150], powerMax: [130, nil, 260, 170],
                          cadence: [80, 90, nil, nil])
        XCTAssertEqual(t.stats(.power), .init(average: 150, maximum: 200, minimum: 100, points: 3))
        XCTAssertEqual(t.stats(.cadence), .init(average: 85, maximum: 90, minimum: 80, points: 2))
        XCTAssertNil(t.stats(.heart))
        XCTAssertEqual(t.peakPower, 260)
        XCTAssertEqual(RideTrace(step: 5, count: 2, durationMs: 10_000, power: [100, 120]).peakPower, 120)
        XCTAssertNil(RideTrace(step: 5, count: 2, durationMs: 10_000).peakPower)
        XCTAssertEqual(t.value(.power, at: 7), nil)
        XCTAssertEqual(t.value(.power, at: 10), 200)
        XCTAssertEqual(t.value(.power, at: 19.9), 150)
        XCTAssertNil(t.value(.power, at: 25))
    }

    func testHeartZonesMatchTheBike() {
        // Max 185: floors 121 (65%), 139 (75%), 158 (85%), 176 (95%).
        XCTAssertEqual(RideTrace.zone(bpm: 120, max: 185), 1)
        XCTAssertEqual(RideTrace.zone(bpm: 121, max: 185), 2)
        XCTAssertEqual(RideTrace.zone(bpm: 138, max: 185), 2)
        XCTAssertEqual(RideTrace.zone(bpm: 139, max: 185), 3)
        XCTAssertEqual(RideTrace.zone(bpm: 158, max: 185), 4)
        XCTAssertEqual(RideTrace.zone(bpm: 175, max: 185), 4)
        XCTAssertEqual(RideTrace.zone(bpm: 176, max: 185), 5)
        XCTAssertEqual(RideTrace.zone(bpm: 29, max: 185), 0)
        XCTAssertEqual(RideTrace.zone(bpm: 231, max: 185), 0)
        XCTAssertEqual(RideTrace.zone(bpm: 150, max: 119), 0)
        // Max 200: 65% is exactly 130 (the 1e-9 keeps exact shares from rounding up).
        XCTAssertEqual(RideTrace.zone(bpm: 130, max: 200), 2)
        XCTAssertEqual(RideTrace.zone(bpm: 129, max: 200), 1)
    }

    func testTimeInZonesPrefersTheRideSummaryThenThePoints() {
        let summary = RideTrace(step: 5, count: 2, durationMs: 10_000, heart: [150, 150], zoneMax: 185,
                                zoneMs: [600_000, 1_200_000, 600_000, 300_000, 0])
        XCTAssertEqual(summary.timeInZones, [600_000, 1_200_000, 600_000, 300_000, 0])
        // 10 min × 0.2 × 1 + 20 × 0.2 × 2 + 10 × 0.2 × 3 + 5 × 0.2 × 4 = 20.0
        XCTAssertEqual(summary.effortScore!, 20.0, accuracy: 1e-9)
        XCTAssertEqual(RideTrace.effortText(summary.effortScore!), "20.0")

        // From points: each heart point adds 5 s to its zone; the last is capped at the ride's end; invalid readings add nothing.
        let points = RideTrace(step: 5, count: 5, durationMs: 22_000, heart: [110, 140, nil, 25, 180], zoneMax: 185)
        XCTAssertEqual(points.timeInZones, [5000, 0, 5000, 0, 2000])
        let expected: Double = (5000.0 + 15_000.0 + 10_000.0) / 60_000.0 * 0.2
        XCTAssertEqual(points.effortScore!, expected, accuracy: 1e-9)

        // No usable max heart rate, or no heart rate: effort is missing, not zero.
        XCTAssertNil(RideTrace(step: 5, count: 2, durationMs: 10_000, heart: [150, 150]).effortScore)
        XCTAssertNil(RideTrace(step: 5, count: 2, durationMs: 10_000, heart: [150, 150], zoneMax: 300).effortScore)
        XCTAssertNil(RideTrace(step: 5, count: 2, durationMs: 10_000, power: [100, 100], zoneMax: 185).timeInZones)
        // zoneMs that isn't 5 entries is ignored.
        XCTAssertNil(RideTrace(step: 5, count: 1, durationMs: 5000, zoneMs: [1, 2, 3]).zoneMs)
    }

    // MARK: The bike's own bytes

    /// `ride-trace-v1.b64`: the 271 bytes the bike's Java encoder (RideTrace.java, Deflater nowrap) wrote.
    private let javaFixture = "rZFBboMwEEWvgmZtJAw2CT5A1U3WXSRdWMFNUMAgYydRI27SO3TZfXOxjglSCFWTTf2lkWf+zJM1PsEeBCXQWtWA4AQ0iCQikDsjbVHrRYs2m/MIawcQS0pTko2kXVmOQnLrXhRy+rv6iryFPHpkwv4NaZoKibOM0EEhwzAhhvTWvnP1SIUrWOJOxpoQfYlyEj0S4rYGaZPxPtB4RuKHuvan1ypiK2l2/p0nsCDwr3YgoFWbSmkL6Na5wsKbUQozW9jSp0+YBqZAqyP9XDoMNtK1vjEHweLBy/6CHqRdb0fUF58XehOs4NmVbgXB91dw/tDnz7Uf6PCx77VW/d/TOR+yy47xEB77yPq7X1n3Aw=="
    /// `ride-trace-v1.expected.json`: what those bytes decode to on the bike (absolute values, nulls = missing),
    /// plus the bike's zone times (from zoneMs, and from the hr points with zoneMs removed), channel stats and effort score.
    private let javaExpected = #"""
    {"step":5,"n":30,"durationMs":148500,"w":[116,125,134,143,152,161,170,null,null,null,206,215,224,233,242,251,260,269,278,287,236,245,254,263,272,281,290,299,308,317],"wMax":[134,143,152,161,170,179,188,null,null,null,224,233,242,251,260,269,278,287,296,305,254,263,272,281,290,299,308,317,326,335],"rpm":[79,80,81,82,83,79,80,null,null,null,79,80,81,82,83,79,80,81,82,83,79,80,81,82,83,79,80,81,82,83],"res":[30,30,30,30,30,30,30,null,null,null,30,30,45,45,45,45,45,45,45,45,45,45,45,45,45,45,45,45,45,45],"hr":[null,null,null,null,127,129,131,133,135,137,139,141,143,145,147,149,151,153,155,157,159,161,null,null,167,169,171,173,175,177],"marks":[{"t":0,"k":"segment","mode":"free","title":"Free ride"},{"t":60,"k":"pause","d":42},{"t":90,"k":"segment","mode":"watch","title":"Watching \"Hulu\" · Ünïcode"}],"zoneMax":185,"zoneMs":[30000,52000,40000,0,0],"zoneTimes":[30000,52000,40000,0,0],"zoneTimesFromPoints":[0,30000,50000,35000,3500],"stats":{"w":{"avg":230.77777777777777,"max":317,"min":116},"wMax":{"avg":248.77777777777777,"max":335,"min":134},"rpm":{"avg":80.88888888888889,"max":83,"min":79},"res":{"avg":40.0,"max":45,"min":30},"hr":{"avg":151.0,"max":177,"min":127}},"effortScore":0.8466666666666667,"effortText":"0.8"}
    """#

    func testDecodesTheBikesJavaFixtureExactly() throws {
        let trace = try TraceCodec.decode(Data(base64Encoded: javaFixture)!)
        let expected = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(javaExpected.utf8)) as? [String: Any])
        func ints(_ key: String) -> [Int?] { (expected[key] as! [Any]).map { ($0 as? NSNumber)?.intValue } }
        XCTAssertEqual(trace.step, expected["step"] as? Int)
        XCTAssertEqual(trace.count, expected["n"] as? Int)
        XCTAssertEqual(trace.durationMs, (expected["durationMs"] as? NSNumber)?.int64Value)
        for channel in RideTrace.Channel.allCases {
            XCTAssertEqual(trace[channel], ints(channel.rawValue), "\(channel)")
        }
        XCTAssertEqual(trace.marks, [.init(second: 0, kind: .segment(mode: "free", title: "Free ride")),
                                     .init(second: 60, kind: .pause(seconds: 42)),
                                     .init(second: 90, kind: .segment(mode: "watch", title: "Watching \"Hulu\" · Ünïcode"))])
        XCTAssertEqual(trace.marks.count, (expected["marks"] as? [Any])?.count)
        XCTAssertEqual(trace.zoneMax, expected["zoneMax"] as? Int)
        XCTAssertEqual(trace.zoneMs, ints("zoneMs").map { Int64($0!) })
        XCTAssertEqual(trace.timeInZones, ints("zoneTimes").map { Int64($0!) })
        var fromPoints = trace; fromPoints.zoneMs = nil
        XCTAssertEqual(fromPoints.timeInZones, ints("zoneTimesFromPoints").map { Int64($0!) })
        let stats = try XCTUnwrap(expected["stats"] as? [String: [String: NSNumber]])
        for channel in RideTrace.Channel.allCases {
            let mine = try XCTUnwrap(trace.stats(channel), "\(channel)")
            let theirs = try XCTUnwrap(stats[channel.rawValue], "\(channel)")
            XCTAssertEqual(mine.average, theirs["avg"]!.doubleValue, accuracy: 1e-9, "\(channel)")
            XCTAssertEqual(mine.maximum, theirs["max"]!.intValue, "\(channel)")
            XCTAssertEqual(mine.minimum, theirs["min"]!.intValue, "\(channel)")
        }
        XCTAssertEqual(trace.effortScore!, (expected["effortScore"] as! NSNumber).doubleValue, accuracy: 1e-12)
        XCTAssertEqual(RideTrace.effortText(trace.effortScore!), expected["effortText"] as? String)
        // And Swift's encoder writes bytes that decode to the same trace.
        XCTAssertEqual(try TraceCodec.decode(TraceCodec.encode(trace)), trace)
    }

    // MARK: Last ride like this

    private let day: TimeInterval = 86_400
    private func ride(_ id: String, _ rider: Rider = .alex, mode: String = "free", title: String = "Free ride", url: String? = nil,
                      daysAgo: Double, minutes: Double = 30, kj: Double = 300, heart: Int? = nil) -> HouseholdRide {
        let ms = Int64(minutes * 60_000)
        return HouseholdRide(id: id, rider: rider, mode: mode, title: title, classURL: url,
                             completedAt: Date(timeIntervalSince1970: 1_790_000_000 - daysAgo * day), durationMs: ms, measuredMs: ms,
                             workJoules: kj * 1000, distanceMeters: 10_000, averageHeart: heart)
    }

    func testPlotKeepsGapsZeroesAndPeakReadingsSeparate() {
        let trace = RideTrace(step: 5, count: 5, durationMs: 23_000, power: [0, nil, 120, 150, nil],
                              powerMax: [0, nil, 170, 200], cadence: [nil, 85])
        let power = trace.plot(.power)
        XCTAssertEqual(power.runs.map { $0.map(\.index) }, [[0], [2, 3]])
        XCTAssertEqual(power.stats, RideTrace.Stats(average: 90, maximum: 150, minimum: 0, points: 3))
        XCTAssertEqual(power.peak, 200)
        XCTAssertEqual(trace.plot(.cadence).peak, 85)
        XCTAssertNil(trace.plot(.heart).stats)
        XCTAssertTrue(trace.plot(.heart).runs.isEmpty)
    }

    func testComparisonKeepsFirstMatchAtEqualPriorityAndTime() {
        let first = ride("first", url: "  class-1 ", daysAgo: 2)
        let second = ride("second", url: "class-1", daysAgo: 2)
        let current = ride("current", url: "class-1", daysAgo: 0)
        let candidates = [ride("older", url: "class-1", daysAgo: 5), first, second, ride("newer", daysAgo: 1)]
        XCTAssertEqual(RideComparison.lastRideLike(current, in: candidates)?.id, "first")
    }

    func testSameClassWinsOverNewerRidesWithTheSameTitle() {
        let me = ride("now", mode: "class", title: "30 min Climb", url: "https://x/class/1", daysAgo: 0)
        let rides = [me, ride("a", mode: "class", title: "30 min Climb", url: "https://x/class/2", daysAgo: 1),
                     ride("b", mode: "class", title: "30 min Climb", url: "https://x/class/1", daysAgo: 5),
                     ride("c", .sam, mode: "class", title: "30 min Climb", url: "https://x/class/1", daysAgo: 2)]
        XCTAssertEqual(RideComparison.lastRideLike(me, in: rides)?.id, "b")
        // No earlier ride of that class: falls back to the same mode and title.
        XCTAssertEqual(RideComparison.lastRideLike(me, in: rides.filter { $0.id != "b" })?.id, "a")
    }

    func testSameModeAndTitleWithinHalfToDoubleTheLength() {
        let me = ride("now", daysAgo: 0, minutes: 30)
        let rides = [me, ride("long", daysAgo: 1, minutes: 61), ride("short", daysAgo: 2, minutes: 14),
                     ride("ok", daysAgo: 3, minutes: 60), ride("older", daysAgo: 4, minutes: 30)]
        XCTAssertEqual(RideComparison.lastRideLike(me, in: rides)?.id, "ok")
    }

    func testThenSameModeWithinAQuarterOfTheLength() {
        let me = ride("now", title: "Free ride", daysAgo: 0, minutes: 40)
        let rides = [me, ride("other-mode", mode: "watch", title: "Hulu", daysAgo: 1, minutes: 40),
                     ride("far", title: "Game", daysAgo: 2, minutes: 51), ride("near", title: "Game", daysAgo: 3, minutes: 50),
                     ride("no-work", title: "Game", daysAgo: 0.5, minutes: 40, kj: 0)]
        var noWork = rides[4]; noWork.measuredMs = 0
        XCTAssertEqual(RideComparison.lastRideLike(me, in: Array(rides.prefix(4)) + [noWork])?.id, "near")
        // Later rides and the ride itself never count.
        XCTAssertNil(RideComparison.lastRideLike(me, in: [me, ride("future", daysAgo: -1)]))
    }

    func testComparisonLine() {
        let me = ride("now", daysAgo: 0, kj: 338, heart: 141)
        let before = ride("before", daysAgo: 9, kj: 300, heart: 144)
        let utc = TimeZone(identifier: "UTC")!
        let c = RideComparison.make(for: me, in: [me, before])!
        XCTAssertEqual(c.outputKJ, 38)
        XCTAssertEqual(c.averageWatts, 21)  // 188 W vs 167 W over 30 min
        XCTAssertEqual(c.averageHeart, -3)
        var style = Date.FormatStyle(timeZone: utc).month(.abbreviated).day(); style.locale = Locale(identifier: "en_US")
        let date = Date(timeIntervalSince1970: 1_790_000_000 - 9 * day).formatted(style)
        // The bike's text: two spaces around each dot, U+2212 for minus.
        XCTAssertEqual(c.line(timeZone: utc),
                       "Compared with your last ride like this (\(date)): +38 kJ output  ·  +21 W avg power  ·  \u{2212}3 bpm avg heart rate")
        // Heart only when both rides heard it; no change reads "same".
        let flat = RideComparison.make(for: ride("now", daysAgo: 0, kj: 300, heart: 140), in: [ride("before", daysAgo: 9, kj: 300)])!
        XCTAssertEqual(flat.line(timeZone: utc), "Compared with your last ride like this (\(date)): same output  ·  same avg power")
        // Each difference is rounded once, half up like Java's Math.round (−0.5 → 0, 2.5 → 3).
        let down = RideComparison.make(for: ride("now", daysAgo: 0, kj: 299.5), in: [ride("before", daysAgo: 9, kj: 300)])!
        XCTAssertEqual(down.outputKJ, 0)
        let up = RideComparison.make(for: ride("now", daysAgo: 0, kj: 302.5), in: [ride("before", daysAgo: 9, kj: 300)])!
        XCTAssertEqual(up.outputKJ, 3)
        XCTAssertEqual(RideComparison.javaRound(-2.5), -2)
        XCTAssertEqual(RideComparison.javaRound(2.5), 3)
        // No ride like it, or no measured work on this ride: no comparison.
        XCTAssertNil(RideComparison.make(for: me, in: [me]))
        var unmeasured = me; unmeasured.measuredMs = 0
        XCTAssertNil(RideComparison.make(for: unmeasured, in: [unmeasured, before]))
    }

    func testEffortTextRoundsHalfUpLikeTheBike() {
        XCTAssertEqual(RideTrace.effortText(0.8466666666666667), "0.8")
        XCTAssertEqual(RideTrace.effortText(27.44), "27.4")
        XCTAssertEqual(RideTrace.effortText(0.25), "0.3")   // printf would say 0.2
        XCTAssertEqual(RideTrace.effortText(0.35), "0.4")   // 0.35 is 0.34999… in binary; Java still says 0.4
        XCTAssertEqual(RideTrace.effortText(0), "0.0")
        XCTAssertEqual(RideTrace.effortText(.nan), "—")
    }
}
