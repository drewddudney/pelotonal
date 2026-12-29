import Foundation
import XCTest
@testable import RideCore

/// Alex and Sam, the made-up household in Private/Household.example.json: how a build with a household of its own knows them.
enum TestHome {
    static let seed: HouseholdSeed = {
        let phone = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../Private/Household.example.json")
        let seed = try! JSONDecoder().decode(HouseholdSeed.self, from: Data(contentsOf: phone))
        HouseholdSeed.use(seed)
        return seed
    }()
    static let server = seed.servers[0]
    static var zone: TimeZone { seed.zone! }
}

class HomeTestCase: XCTestCase {
    override func setUp() {
        super.setUp()
        HouseholdSeed.use(TestHome.seed)
        HomeTime.use(nil)
    }
}

extension Rider {
    static let allCases = TestHome.seed.members
    static let alex = allCases[0]
    static let sam = allCases[1]
}

extension EquipmentRoster {
    static let seeded = EquipmentRoster(Rider.allCases)
}

extension Prize {
    /// "2027-01" at home.
    static func parseStart(_ month: String) -> Date { start(of: Challenges.YearMonth(month)!) }
}

extension RaceRules {
    static func rule(_ counts: Counts?, from: String? = nil, challenges: Bool = true, dollars: Int = 100, percent: [String: Int] = [:]) -> Rule {
        Rule(from: from.map { Challenges.YearMonth($0)! }, counts: counts, challenges: challenges, dollars: dollars, percent: percent)
    }
    /// Miles, then heart-zone points, then the red Move ring, with a prize every month and challenges since October 12.
    static let changing = RaceRules(rules: [rule(.distance, from: "2026-10"), rule(.points, from: "2026-12"),
                                            rule(.move, from: "2027-01", percent: ["alex": 80])], challengesFrom: Challenges.civilDay(2026, 10, 12))
}

extension HouseholdSettings {
    init(_ riders: [Rider], _ race: RaceRules, move: [MoveMonths.Total] = []) {
        self.init()
        participants = riders
        self.race = race
        self.move = MoveMonths(move)
    }
}
