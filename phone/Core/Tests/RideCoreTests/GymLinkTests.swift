import XCTest
@testable import RideCore

final class GymLinkTests: XCTestCase {
    private let key = "hgc_" + String(repeating: "aZ9_-", count: 8) + "abc"

    func testTheCodeOfAHomeHoldsItsAddressAndTheKey() throws {
        // The same text as in server/tests/test_network.py.
        let link = try XCTUnwrap(GymLink("homegym://connect/gym.example.ts.net:8443#" + key))
        XCTAssertEqual(link.address.url.absoluteString, "https://gym.example.ts.net:8443")
        XCTAssertEqual(link.key, key)
        XCTAssertEqual(GymLink(" homegym://connect/gym.example.org/home#\(key)\n")?.address.url.absoluteString, "https://gym.example.org/home")
    }

    func testAnythingElseIsNoWayToAHome() {
        for text in ["", "https://gym.example.org#" + key, "homegym://apptime/use", "homegym://connect/#" + key,
                     "homegym://connect/gym.example.org", "homegym://connect/gym.example.org#", "homegym://connect/gym.example.org#hgc_short",
                     "homegym://connect/gym.example.org#\(key)#\(key)", "homegym://connect/gym.example.org#\(key)x",
                     "homegym://connect/http://gym.example.org#" + key, "homegym://connect/me:word" + "@gym.example.org#" + key,
                     "homegym://connect/gym.example.org?a=b#" + key, "ridearcade://pair#" + key] {
            XCTAssertNil(GymLink(text), text)
        }
    }
}
