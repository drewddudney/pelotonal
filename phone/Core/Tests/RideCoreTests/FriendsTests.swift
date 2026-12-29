import XCTest
@testable import RideCore

final class FriendsTests: HomeTestCase {
    private static let code = "npub180cvv07tjdrrgpa0j7j7tmnyl2yr6yr7l8j4s3evf6u64th6gkwsyjh6w6"          // the example of NIP-19
    private let stub = StubTransport()
    private var client: HomeGymClient { HomeGymClient(baseURL: URL(string: "https://gym.example")!, session: stub) }
    private let off = #"{"on": false, "nickname": "", "canRide": false, "leftovers": false}"#

    func testACodeIsFoundInAMessage() {
        let code = Self.code
        for text in [code, " \(code)\n", "nostr:\(code)", code.uppercased(), "My friend code: \(code). See you!", "npub1short \(code)"] {
            XCTAssertEqual(FriendCode.find(in: text), code, text)
        }
        for text in ["", "npub1", String(code.dropLast()), code + "q", "nsec1" + code.dropFirst(5), "https://example.org"] {
            XCTAssertNil(FriendCode.find(in: text), text)
        }
        XCTAssertEqual(code.count, FriendCode.length)
    }

    func testAPostNobodyKnowsCostsOnlyItself() async throws {
        stub.reply(#"""
        {"on": true, "nickname": "Otter", "workouts": true, "rides": false, "canRide": false, "code": "\#(Self.code)", "qr": ["1"], "nearby": [], "unseen": 1,
         "friends": [{"code": "\#(Self.code)", "name": "Robin", "lastAt": null}], "checking": false, "problem": "", "posts": [
         {"id": "a", "name": "Robin", "mine": false, "waiting": false, "app": "Pelotonal", "at": "2030-03-14T12:00:00Z", "kind": "workout", "title": "Push",
          "seconds": 2520, "pounds": 9240, "sets": 20, "reps": 168, "bests": ["Bench Press"], "reactions": [{"emoji": "🔥", "count": 2, "mine": true, "names": ["Casey"]}]},
         {"id": "b", "kind": "dance"}, 7]}
        """#)
        let page = try await client.friends(profile: "alex")
        XCTAssertEqual(page.posts.map(\.title), ["Push"])
        XCTAssertEqual(page.latest?.cheers, ["Casey"])
        stub.reply(#"{"on": false, "nickname": "", "canRide": false, "leftovers": true}"#)
        let resting = try await client.friends(profile: "alex")
        XCTAssertTrue(!resting.on && resting.leftovers && !resting.canRide && resting.posts.isEmpty)
    }

    func testWhatIsAsked() async throws {
        func asked(_ work: () async throws -> Void) async throws -> String {
            stub.reply(off); try await work()
            return "\(stub.last?.httpMethod ?? "") \(stub.last?.url?.path ?? "") \(stub.lastBody.map { String(decoding: $0, as: UTF8.self) } ?? "-")"
        }
        let page = "/v1/profiles/alex/friends"
        var found = try await asked { _ = try await client.friends(profile: "alex") }
        XCTAssertEqual(found, "GET \(page) -")
        found = try await asked { _ = try await client.share(profile: "alex", settings: FriendsSettings(workouts: true)) }
        XCTAssertEqual(found, #"PUT \#(page) {"workouts":true}"#)
        XCTAssertEqual(stub.last?.value(forHTTPHeaderField: "Content-Type"), "application/json")
        found = try await asked { _ = try await client.follow(profile: "alex", code: Self.code) }
        XCTAssertEqual(found, #"POST \#(page)/follow {"code":"\#(Self.code)"}"#)
        found = try await asked { _ = try await client.unfollow(profile: "alex", code: Self.code) }
        XCTAssertEqual(found, "DELETE \(page)/follow/\(Self.code) -")
        found = try await asked { _ = try await client.takeBack(profile: "alex", post: nil) }
        XCTAssertEqual(found, "DELETE \(page)/posts -")
        found = try await asked { _ = try await client.takeBack(profile: "alex", post: "ab12") }
        XCTAssertEqual(found, "DELETE \(page)/posts/ab12 -")
        found = try await asked { try await client.seenFriends(profile: "alex") }
        XCTAssertEqual(found, "POST \(page)/seen {}")
        do { _ = try await client.unfollow(profile: "alex", code: "../me"); XCTFail("a path in a code") } catch {}
    }

    func testTheServerSaysWhatIsWrong() async {
        for (status, words) in [(400, "This is your own code"), (403, "Only workouts you made yourself can be shared"), (503, "Friends does not answer on the home server")] {
            stub.reply(#"{"error": "\#(words)"}"#, status: status)
            do { _ = try await client.share(profile: "alex", workout: "w"); XCTFail("refused") } catch {
                XCTAssertEqual((error as? HomeGymError)?.friendsWords, words)
                XCTAssertEqual((error as? HomeGymError)?.friendsChangeWords, words)
            }
        }
        stub.reply("no", status: 502)
        do { _ = try await client.friends(profile: "alex"); XCTFail("down") } catch {
            XCTAssertEqual((error as? HomeGymError)?.friendsWords, "The workout service is temporarily unavailable. Pelotonal will retry.")
            XCTAssertEqual((error as? HomeGymError)?.friendsChangeWords, "Your gym didn’t answer. Try again.")
        }
    }

    func testAnOlderCompanionHasNoFriends() throws {
        let old = try HomeGymDecoding.decoder.decode(GymMe.self, from: Data(#"{"user": {}, "profiles": [], "version": 1}"#.utf8))
        let new = try HomeGymDecoding.decoder.decode(GymMe.self, from: Data(#"{"user": {}, "profiles": [], "version": 1, "friends": true}"#.utf8))
        XCTAssertNil(old.friends)
        XCTAssertEqual(new.friends, true)
    }
}
