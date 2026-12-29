import Foundation
import XCTest
@testable import RideCore

final class HealthExportTests: HomeTestCase {
    private let origin = Date(timeIntervalSince1970: 1_790_000_000)

    private func span(_ offset: TimeInterval, _ seconds: TimeInterval) -> DateInterval {
        DateInterval(start: origin.addingTimeInterval(offset), duration: seconds)
    }

    func testCoverageRetainsNestedWorkoutsAndChecksExactThreshold() {
        let workouts = [span(190, 10), span(30, 5), span(-400, 450), span(20, 5)]
        for checks in [1, 100] {
            let coverage = WorkoutCoverage(workouts, checks: checks)
            XCTAssertTrue(coverage.coversHalf(of: span(40, 20)))
            XCTAssertFalse(coverage.coversHalf(of: span(40, 21)))
            XCTAssertFalse(coverage.coversHalf(of: span(50, 140)))
            XCTAssertTrue(coverage.coversHalf(of: span(50, 140), including: [span(70, 70)]))
            XCTAssertFalse(coverage.coversHalf(of: span(201, 10)))
        }
    }

    func testUnsortedWorkoutsGiveTheSameDecisionsAsSummingIntersections() {
        let workouts = (0..<137).map { span(Double(($0 * 37) % 137) * 100, Double(($0 * 19) % 120)) }
        let coverage = WorkoutCoverage(workouts, checks: 200)
        for i in 0..<200 {
            let session = span(Double(i * 71), Double(i % 17 + 1) * 30)
            let total = workouts.reduce(0.0) { $0 + (session.intersection(with: $1)?.duration ?? 0) }
            XCTAssertEqual(coverage.coversHalf(of: session), total >= session.duration / 2)
        }
    }

    func testLiftCombinesExistingWorkoutWithAnEarlierExportInTheSamePass() {
        func lift(_ id: String, _ start: Double) -> GymActivity {
            let interval = span(start, 600)
            return GymActivity(id: id, title: "Lift", start: interval.start, end: interval.end, hasSets: true)
        }
        let first = lift("first", 0)
        let second = lift("second", 500)
        let third = lift("third", 1100)
        let pending = TonalHealthExport.pending([third, second, first], saved: [],
                                               existingWorkouts: [span(800, 200)], now: span(0, 2000).end)
        XCTAssertEqual(pending.map(\.id), ["first", "third"])
    }

    func testCloudHeartSummaryKeepsReadingsWhenZonesAreUnavailable() throws {
        let complete = try XCTUnwrap(RideHeartSummary(#"{"avg":138,"max":167,"ms":1800000,"zoneMax":185,"zones":[1,2,3,4,5]}"#))
        XCTAssertEqual(complete.average, 138)
        XCTAssertEqual(complete.maximum, 167)
        XCTAssertEqual(complete.zoneMax, 185)
        XCTAssertEqual(complete.zoneMs, [1, 2, 3, 4, 5])
        let partial = try XCTUnwrap(RideHeartSummary(#"{"avg":138,"ms":10,"zoneMax":119,"zones":[1,2,3,4,5]}"#))
        XCTAssertEqual(partial.maximum, 138)
        XCTAssertNil(partial.zoneMs)
        XCTAssertNil(partial.zoneMax)
        XCTAssertNil(RideHeartSummary(#"{"avg":231}"#))
        XCTAssertNil(RideHeartSummary("bad JSON"))
    }
}
