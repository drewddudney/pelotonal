import XCTest
@testable import RideCore

final class HouseholdDirectoryTests: HomeTestCase {
    private let stub = StubTransport()
    private var client: HomeGymClient!
    private let address = try! CompanionAddress("https://club.example/gym/")
    private let account = ##"""
        {"version":1, "apiVersion":2, "user":{"profile":"p_2"}, "profiles":[
            {"key":"p_2","name":"River","color":"#25ADBC","watchSlot":1,"canWrite":false},
            {"key":"Ab9","name":"Kai","bikeSlot":0,"tonalSlot":0,"canWrite":true}
        ],"rideFeed":true}
        """##

    override func setUp() {
        super.setUp()
        stub.reset()
        client = HomeGymClient(baseURL: address.url, session: stub)
    }

    func testDirectoryControlsAuthorizationDisplayAndEquipmentEvenIfReordered() async throws {
        stub.reply(account)
        var me = try await client.me()
        let directory = try HouseholdDirectory(account: me, address: address)
        XCTAssertEqual(stub.last?.url?.path, "/gym/v1/me")
        XCTAssertFalse(directory.ridesFromCloud)
        XCTAssertEqual(directory.riders.map(\.name), ["River", "Kai"])
        let river = try XCTUnwrap(directory.rider(id: directory.suggestedID))
        XCTAssertEqual(river.color, 0x25ADBC)
        XCTAssertEqual(river.partner.name, "Kai")
        XCTAssertEqual(river.bikeSlot, 1)
        XCTAssertEqual(BikePackets.watchHeart(bpm: 110, rider: river), Data([1, 1, 110]))
        me.profiles[0].name = "R."
        me.profiles.reverse()
        let renamed = try HouseholdDirectory(account: me, address: address)
        XCTAssertEqual(renamed.rider(key: "p_2"), river)
        XCTAssertEqual(renamed.rider(id: river.id)?.name, "R.")
        let roster = EquipmentRoster(renamed.riders)
        let state = try BikePackets.rideState(Data([2,2,1,0,1,0,0,0,7,0,0,0]), roster: roster)
        XCTAssertEqual(state.rider, river)
        XCTAssertEqual(TonalLinkProtocol.state(Data([2,1,3]), roster: roster)?.people, Set([river, river.partner]))
        let invitation = try XCTUnwrap(PartnerInvite.make(from: river))
        XCTAssertEqual(PartnerInvite(text: invitation.text, members: renamed.riders)?.from, river)
        XCTAssertNil(PartnerInvite(text: invitation.text, members: Rider.allCases))
        let other = try HouseholdDirectory(account: me, address: CompanionAddress("https://club.example/other"))
        XCTAssertNil(other.rider(id: river.id))
        XCTAssertNil(PartnerInvite(text: invitation.text, members: other.riders))
        let decoded = try JSONDecoder().decode(Rider.self, from: JSONEncoder().encode(river))
        XCTAssertEqual(decoded.name, "River")
        XCTAssertEqual(decoded.partner, river.partner)
    }

    func testTheServerNamesItsCoachAndPassesQuestionsOn() async throws {
        stub.reply(account.replacingOccurrences(of: #""rideFeed":true"#, with: #""rideFeed":true, "coach":{"name":" Robin ","path":"/coach"}"#))
        let me = try await client.me()
        let directory = try HouseholdDirectory(account: me, address: address)
        XCTAssertEqual(directory.coachName, "Robin")
        XCTAssertEqual(directory.coachAddress, "https://club.example/gym/coach")
        XCTAssertTrue(directory.hasServerCoach)
        let token = "hgc_" + String(repeating: "a", count: 43)
        let signedIn = try HomeGymClient(authorizing: address, token: token, session: stub)
        let coach = try XCTUnwrap(signedIn.coach(at: directory.coachAddress!))
        stub.reply(#"{"url":"https://ring.example/authorize?state=1"}"#)
        let page = try await coach.connectOura(profile: "p_2")
        XCTAssertEqual(page.absoluteString, "https://ring.example/authorize?state=1")
        XCTAssertEqual(stub.last?.url?.absoluteString, "https://club.example/gym/coach/v1/profiles/p_2/oura/connect")
        XCTAssertEqual(stub.last?.value(forHTTPHeaderField: "Authorization"), "Bearer " + token)
        // The server's key never goes to a coach at another address, nor to a neighbor on the same host.
        for elsewhere in ["https://coach.example/coach", "https://club.example/gymnast/coach", "https://club.example:8443/gym/coach"] {
            _ = try? await XCTUnwrap(signedIn.coach(at: elsewhere)).status()
            XCTAssertEqual(stub.last?.url?.absoluteString.hasPrefix(elsewhere), true)
            XCTAssertNil(stub.last?.value(forHTTPHeaderField: "Authorization"), elsewhere)
        }
        // A new name is a matter of looks. No coach, or a path that leads elsewhere: none.
        var next = me
        next.coach?.name = "Sage"
        XCTAssertTrue(try HouseholdDirectory(account: next, address: address).onlyLooksDiffer(from: directory))
        for path in [nil, "coach", "//evil.example/coach", "/../coach"] as [String?] {
            next.coach = path.map { GymCoach(name: "Robin", path: $0) }
            let other = try HouseholdDirectory(account: next, address: address)
            XCTAssertNil(other.coachAddress, path ?? "none")
            XCTAssertFalse(other.hasServerCoach)
        }
    }

    func testANewColorOrNameLeavesTheHouseholdStandingButAccessOrHardwareDoesNot() async throws {
        stub.reply(account)
        let me = try await client.me()
        let now = try HouseholdDirectory(account: me, address: address)
        func changed(_ change: (inout GymMe) -> Void) throws -> HouseholdDirectory {
            var next = me
            change(&next)
            return try HouseholdDirectory(account: next, address: address)
        }
        XCTAssertFalse(now.onlyLooksDiffer(from: now), "nothing changed at all")
        for looks in [try changed { $0.profiles[0].color = "#DCFF31" }, try changed { $0.profiles[1].name = "Kai Ora" },
                      try changed { $0.profiles[0].name = "Kai" }] {
            XCTAssertNotEqual(looks, now)
            XCTAssertTrue(looks.onlyLooksDiffer(from: now))
            XCTAssertTrue(now.onlyLooksDiffer(from: looks))
            XCTAssertEqual(looks.footing, now.footing)
        }
        // Pictures and letters aren't part of the directory: another file keeps them.
        XCTAssertEqual(try changed { $0.profiles[0].photo = PersonPhoto(etag: nil, updatedAt: 5); $0.profiles[0].initials = "X" }, now)

        let others = [try changed { $0.profiles.removeLast() }, try changed { $0.profiles.reverse() },
                      try changed { $0.profiles[0].watchSlot = nil }, try changed { $0.profiles[1].tonalSlot = nil },
                      try changed { $0.user.profile = "Ab9" }, try changed { $0.rideFeed = nil },
                      try changed { $0.coachURL = "https://club.example/coach" }, try changed { $0.profiles[0].key = "p_3" },
                      try HouseholdDirectory(account: me, address: CompanionAddress("https://club.example/other")),
                      try HouseholdDirectory(account: me, address: address, accessID: UUID())]
        for other in others {
            XCTAssertFalse(other.onlyLooksDiffer(from: now))
            XCTAssertNotEqual(other.footing, now.footing)
        }
        // With a new color as well it is still more than looks.
        XCTAssertFalse(try changed { $0.profiles[0].color = "#DCFF31"; $0.profiles[0].watchSlot = nil }.onlyLooksDiffer(from: now))
        // Leaving a server is never a matter of looks.
        let suite = "looks-\(UUID())", defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let gone = HouseholdDirectory.disconnect(from: address, in: defaults)
        XCTAssertFalse(gone.onlyLooksDiffer(from: now))
        XCTAssertFalse(now.onlyLooksDiffer(from: gone))
        // The person stays the same owner with the new color.
        let river = try XCTUnwrap(try changed { $0.profiles[0].color = "#DCFF31" }.rider(key: "p_2"))
        XCTAssertEqual(river, now.rider(key: "p_2"))
        XCTAssertEqual(river.color, 0xDCFF31)
    }

    func testNoImplicitOwnerOrSlotEvenForFamiliarNames() async throws {
        stub.reply(#"{"version":1,"user":{},"profiles":[{"key":"alex","name":"Alex","canWrite":true}]}"#)
        let me = try await client.me()
        let directory = try HouseholdDirectory(account: me, address: address)
        let member = try XCTUnwrap(directory.riders.first)
        XCTAssertFalse(member.isSeeded)
        XCTAssertNil(member.bikeSlot)
        XCTAssertNil(member.tonalSlot)
        XCTAssertNil(BikePackets.watchHeart(bpm: 120, rider: member))
        XCTAssertTrue(BikePackets.command(.endAndSave, wearer: member).isEmpty)
        XCTAssertNil(TonalLinkProtocol.command(.end, wearer: member))
        XCTAssertFalse(member.hasPartner)
        XCTAssertTrue(Challenges.current(rides: [], now: Date(), race: .changing, members: [member]).progress.isEmpty)
        XCTAssertThrowsError(try BikePackets.rideState(Data([2,2,0,0,0,0,0,0,7,0,0,0]), roster: EquipmentRoster([member])))
        let previous = try HouseholdDirectory(account: me, address: CompanionAddress(TestHome.server))
        XCTAssertEqual(previous.rider(key: "alex"), .alex)
        XCTAssertEqual(previous.rider(key: "alex")?.hasPartner, false)
    }

    func testInvalidDuplicateAndAmbiguousProfilesFailClosed() async throws {
        stub.reply(account)
        var me = try await client.me()
        me.profiles[1].bikeSlot = 1
        XCTAssertThrowsError(try HouseholdDirectory(account: me, address: address))
        me.profiles[1] = me.profiles[0]
        XCTAssertThrowsError(try HouseholdDirectory(account: me, address: address))
        me.profiles[1].key = "../me"
        XCTAssertThrowsError(try HouseholdDirectory(account: me, address: address))
        me.profiles = []
        XCTAssertTrue(try HouseholdDirectory(account: me, address: address).riders.isEmpty)
    }

    func testAddressNormalizationAndPrivateOrigin() throws {
        XCTAssertEqual(try CompanionAddress(" https://CLUB.Example:443/gym/// "), address)
        XCTAssertNoThrow(try CompanionAddress("http://127.0.0.1:8745"))
        for url in ["", "http://outside.example", "ftp://club.example", "https://user@club.example",
                    "https://club.example/?key=bad", "https://club.example/#fragment", "https://club.example/../me"] {
            XCTAssertThrowsError(try CompanionAddress(url))
        }
    }

    func testServerRideHistoryIsScopedAndResultsIncludeAllMembers() async throws {
        stub.reply(account)
        var me = try await client.me()
        me.profiles.append(GymProfile(key: "outside2", name: "River"))
        let directory = try HouseholdDirectory(account: me, address: address)
        stub.reply(#"""
        {"total":4,"offset":0,"settings":{"monthlyDollars":90,"goalMinutes":{"p_2":60},"fundName":{"Ab9":"Trip"},"race":{"counts":"points","challenges":true,"riders":["Ab9","p_2","outside2"]}},"items":[
          {"id":"z2","rider":"p_2","durationMs":60000,"completedAt":"2026-12-12T12:00:00Z","zoneMax":185,"zoneMs":[0,60000,0,0,0]},
          {"id":"z2","rider":"p_2","durationMs":60000,"completedAt":"2026-12-12T12:00:00Z","zoneMs":[0,60000,0,0,0]},
          {"id":"z5","rider":"Ab9","durationMs":60000,"completedAt":"2026-12-11T12:00:00Z","zoneMs":[0,0,0,0,60000]},
          {"id":"private","rider":"outside","durationMs":60000,"completedAt":"2026-12-12T12:00:00Z","zoneMs":[0,0,0,0,60000]}
        ]}
        """#)
        let source = try await client.rideFeed(for: directory)
        XCTAssertEqual(stub.last?.url?.path, "/gym/v1/rides")
        XCTAssertEqual(source.rides.map(\.id), ["z2", "z5"])
        XCTAssertEqual(source.rides.first?.zoneMax, 185)
        let kai = try XCTUnwrap(directory.rider(key: "Ab9"))
        let river = try XCTUnwrap(directory.rider(key: "p_2"))
        XCTAssertEqual(source.settings.goalMinutes[river], 60)
        let december = source.settings.month(containing: Prize.parseStart("2026-12"), rides: source.rides, now: Prize.parseStart("2027-01"))
        XCTAssertEqual(december.ranked.count, 3)
        XCTAssertEqual(december.winners, [kai])
        XCTAssertEqual(december.total(kai), 300)
        XCTAssertEqual(december.total(river), 75)
        XCTAssertEqual(december.totalText(river), "0.75 pts")
        XCTAssertEqual(december.gap(for: river), 225)
        XCTAssertEqual(december.dollars[kai], 0, "no prize was set")
        XCTAssertTrue(december.bonus.isEmpty)
        stub.reply(#"{"total":5,"items":[]}"#)
        do { _ = try await client.rideFeed(for: directory); XCTFail("partial results must not replace the cache") }
        catch let error as HomeGymError { guard case .decoding = error else { return XCTFail("\(error)") } }
    }

    func testPagesAdvanceByServerRowsEvenWhenSomeAreOutsideTheRoster() async throws {
        stub.reply(account)
        let directory = try await client.directory(for: client.me())
        stub.reply(pages: [
            #"""
              {"total":3,"offset":0,"settings":{"monthlyDollars":15},"items":[
               {"id":"hidden","rider":"outside","durationMs":12000,"completedAt":"2025-01-01T00:00:00Z"},
               {"id":"ride-a","rider":"p_2","durationMs":12000,"completedAt":"2025-04-02T00:00:00Z"}]}
              """#,
            #"{"total":3,"offset":2,"items":[{"id":"ride-b","rider":"Ab9","durationMs":10000,"completedAt":"2025-08-05T00:00:00Z"}]}"#
        ])
        let feed = try await client.rideFeed(for: directory)
        XCTAssertEqual(stub.last?.url?.query, "limit=100&offset=2")
        XCTAssertEqual(feed.rides.map(\.id), ["ride-b", "ride-a"])
        XCTAssertEqual(feed.settings.race, .off, "a prize alone, as older servers send it, makes no race")
        XCTAssertFalse(feed.raceIsShared)
    }

    func testRejectsDuplicatePagesAndAChangingServerCount() async throws {
        stub.reply(account)
        let directory = try await client.directory(for: client.me())
        let first = #"{"total":2,"offset":0,"items":[{"id":"a","rider":"Ab9","durationMs":1000,"completedAt":"2025-04-02T00:00:00Z"}]}"#
        for second in [first, #"{"total":3,"offset":1,"items":[]}"#, #"{"total":2,"offset":1,"items":[]}"#] {
            stub.reply(pages: [first, second])
            do {
                _ = try await client.rideFeed(for: directory)
                XCTFail("An incomplete refresh must not replace the previous standings.")
            } catch let failure as HomeGymError {
                guard case .decoding = failure else { return XCTFail("Unexpected page failure") }
            }
        }
    }

    func testStatusNeedsOneBackendAnswerForTheExactOwner() async throws {
        stub.reply(#"""
        {"ok":true,"profiles":[
           {"key":"p_2","openWorkout":true,"openWorkoutSource":"backend"},
           {"key":"p_3","openWorkout":false,"openWorkoutSource":"unavailable"},
           {"key":"p_4","openWorkout":true,"openWorkoutSource":"backend"},
           {"key":"p_4","openWorkout":false,"openWorkoutSource":"backend"}
        ]}
        """#)
        let status = try await client.status()
        XCTAssertEqual(stub.last?.url?.path, "/gym/v1/status")
        XCTAssertEqual(status.lifting(profile: "p_2"), true)
        for key in ["P_2", "p_3", "p_4", "missing"] { XCTAssertNil(status.lifting(profile: key)) }
        stub.reply(#"{"ok":false,"profiles":[{"key":"p_2","openWorkout":false,"openWorkoutSource":"backend"}]}"#)
        let unavailable = try await client.status()
        XCTAssertNil(unavailable.lifting(profile: "p_2"))
    }

    /// What is open to the machines, and a start that is under way, go on through a new color and nothing else.
    func testANewColorLeavesTheWatchAndItsMachinesAlone() throws {
        let account = try JSONDecoder().decode(GymMe.self, from: Data(account.utf8))
        let first = try HouseholdDirectory(account: account, address: address)
        let worn = WatchProfile.Selection(scope: first.scope, ownerID: first.riders[1].id, changed: .init(timeIntervalSince1970: 100))
        let now = WatchProfile(directory: first, selection: worn, automatic: true)
        var painted = account
        painted.profiles[0].color = "#DCFF31"
        painted.profiles[1].name = "Kai Ora"
        let looks = try HouseholdDirectory(account: painted, address: address)
        let next = WatchProfile(directory: looks, selection: worn, automatic: true)
        XCTAssertNotEqual(next, now)
        XCTAssertTrue(next.onlyLooksDiffer(from: now))
        XCTAssertFalse(now.onlyLooksDiffer(from: now), "nothing changed at all")
        // The start asked for under the old name is still this Watch's.
        let start = Date(timeIntervalSince1970: 200)
        let request = try XCTUnwrap(WatchLaunch(profile: now, sport: .strength, at: start))
        XCTAssertTrue(request.matches(next, sport: .strength, at: start.addingTimeInterval(5)))

        let other = WatchProfile.Selection(scope: first.scope, ownerID: first.riders[0].id)
        painted.profiles[1].tonalSlot = nil
        let moved = try HouseholdDirectory(account: painted, address: address)
        for more in [WatchProfile(directory: looks, selection: other, automatic: true), WatchProfile(directory: looks, selection: worn, automatic: false),
                     WatchProfile(directory: looks, selection: nil, automatic: true), WatchProfile(directory: moved, selection: worn, automatic: true),
                     WatchProfile(directory: first, selection: other, automatic: true)] {
            XCTAssertFalse(more.onlyLooksDiffer(from: now))
        }
    }

    func testAssignmentSurvivesAChangeOfDisplayNameButNotARevocation() throws {
        let account = try JSONDecoder().decode(GymMe.self, from: Data(account.utf8))
        let first = try HouseholdDirectory(account: account, address: address)
        let initial = WatchProfile.Selection(scope: first.scope, ownerID: first.riders[1].id, changed: .init(timeIntervalSince1970: 100))
        var profile = WatchProfile(directory: first, selection: initial, automatic: true)
        XCTAssertFalse(profile.accept(.init(scope: first.scope, ownerID: first.riders[0].id, changed: initial.changed)))
        XCTAssertFalse(profile.accept(.init(scope: "previous", ownerID: first.riders[0].id)))
        var renamed = account
        renamed.profiles[1].name = "New name"
        renamed.profiles.reverse()
        let after = try HouseholdDirectory(account: renamed, address: address)
        let updated = WatchProfile(directory: after, selection: initial, automatic: true)
        XCTAssertEqual(updated.owner?.name, "New name")
        let sent = try JSONEncoder().encode(updated)
        let received = try JSONDecoder().decode(WatchProfile.self, from: sent)
        XCTAssertEqual(received.owner?.tonalSlot, 0)
        renamed.profiles.removeFirst()
        let revoked = try HouseholdDirectory(account: renamed, address: address)
        let restricted = WatchProfile(directory: revoked, selection: initial, automatic: true)
        XCTAssertNil(restricted.owner)
        XCTAssertNil(restricted.selection)
        XCTAssertFalse(restricted.directory.riders[0].hasPartner)
        XCTAssertNil(EquipmentRoster(restricted.directory.riders).bike(0))
    }

    func testAnotherHomeNeverInheritsARaceOrAPrize() async throws {
        stub.reply(account)
        let directory = try await HouseholdDirectory(account: client.me(), address: address)
        stub.reply(#"{"items":[]}"#)
        let empty = try await client.rideFeed(for: directory)
        XCTAssertEqual(empty.settings.race, .off)
        XCTAssertEqual(empty.settings.prize(for: Date()), 0)
        XCTAssertEqual(empty.settings.current([], at: Date()).ranked.count, 2)
        var settings = empty.settings
        settings.race = RaceRules(rules: [RaceRules.rule(.distance, from: "2027-01")])
        XCTAssertEqual(settings.prize(for: Prize.parseStart("2026-12")), 0)
        XCTAssertEqual(settings.prize(for: Prize.parseStart("2027-01")), 100)
        settings.participants = Array(directory.riders.prefix(1))
        XCTAssertEqual(settings.prize(for: Prize.parseStart("2027-01")), 0, "nobody races alone")
    }

    /// The household this build came with moves to a server with a ride feed: the same people, with their server's new keys.
    func testAHouseholdOfItsOwnKeepsItsPeopleWhenItsServerIsReplaced() async throws {
        let gym = try HomeGymClient(baseURL: CompanionAddress(TestHome.server).url, session: stub)
        stub.reply(#"""
        {"version":1,"user":{},"rideFeed":true,"timeZone":"Europe/Berlin","profiles":[
          {"key":"p0000000000000000000000000000000a","name":"Alex","icloud":"Alex","bikeSlot":0},{"key":"sam","name":"Sammy"}]}
        """#)
        let directory = try await gym.directory(for: gym.me())
        XCTAssertEqual(directory.riders, [.alex, .sam])
        XCTAssertEqual(directory.riders.map(\.profileKey), ["p0000000000000000000000000000000a", "sam"])
        XCTAssertEqual(directory.riders.map(\.tonalSlot), [0, 1], "their Watches stay theirs")
        XCTAssertTrue(directory.isOwn)
        XCTAssertFalse(directory.ridesFromCloud)
        XCTAssertEqual(directory.timeZone, "Europe/Berlin")
        // Until it sends settings, the rules the build came with hold for the keys it has now.
        stub.reply(#"{"items":[]}"#)
        let feed = try await gym.rideFeed(for: directory)
        XCTAssertEqual(feed.settings.race.rule(on: Prize.parseStart("2027-03")).percent, ["p0000000000000000000000000000000a": 95])
        XCTAssertEqual(feed.settings.club, TestHome.seed.club)
        XCTAssertFalse(feed.raceIsShared)
        stub.reply(#"{"settings":{},"items":[]}"#)
        let off = try await gym.rideFeed(for: directory)
        XCTAssertEqual(off.settings.race, .off, "once it has settings, no race in them means none")
    }

    func testAnOlderVersionsDirectoryStillLoads() throws {
        let me = try JSONDecoder().decode(GymMe.self, from: Data(#"{"version":1,"user":{},"profiles":[{"key":"alex","name":"Alex"},{"key":"sam","name":"Sam"}]}"#.utf8))
        let now = try HouseholdDirectory(account: me, address: CompanionAddress(TestHome.server))
        var saved = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(now)) as? [String: Any])
        XCTAssertEqual(saved["usesLegacyBike"] as? Bool, true)
        XCTAssertNil(saved["timeZone"])
        saved["another"] = 1
        XCTAssertEqual(try JSONDecoder().decode(HouseholdDirectory.self, from: JSONSerialization.data(withJSONObject: saved)), now)
        XCTAssertFalse(now.onlyLooksDiffer(from: now))
        // Alone, each is one plain word, as it always was.
        XCTAssertEqual(String(decoding: try JSONEncoder().encode([Rider.alex]), as: UTF8.self), #"["Alex"]"#)
    }

    func testAMonthOnTheMoveRingGoesToTheServer() async throws {
        stub.reply(account)
        let directory = try await client.directory(for: client.me()), rider = try XCTUnwrap(directory.rider(key: "p_2"))
        let total = try XCTUnwrap(MoveMonths.Total(rider: rider, month: "2027-01", calories: 8_039, read: Date(timeIntervalSince1970: 1_800_000_000.5)))
        stub.reply(#"{"kept":true}"#)
        try await client.share(total)
        XCTAssertEqual(stub.last?.httpMethod, "PUT")
        XCTAssertEqual(stub.last?.url?.path, "/gym/v1/profiles/p_2/move")
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(stub.lastBody)) as? [String: Any])
        XCTAssertEqual(body as NSDictionary, ["month": "2027-01", "calories": 8_039, "at": 1_800_000_000_500])
        stub.reply(#"{"kept":false}"#)
        let kept = try await client.share(total)
        XCTAssertFalse(kept, "the server has a newer reading: nothing went wrong")
        stub.reply(#"{"error":"The race does not go by the Move ring in this month"}"#, status: 409)
        let wanted = try await client.share(total)
        XCTAssertFalse(wanted, "the race has just changed: nothing went wrong either")
        stub.reply(#"{"error":"You cannot change this profile"}"#, status: 403)
        do { try await client.share(total); XCTFail("a refusal is one") } catch { XCTAssertEqual((error as? HomeGymError)?.isDenied, true) }
    }

    /// An installed app of a household of its own: whichever of the app and its server is replaced first, and back again,
    /// everything it has written down about these two stays theirs.
    func testWhatThePhoneHasWrittenDownStaysWithThePeopleWhenTheirServerChangesTheirKeys() async throws {
        let suite = "RideCore.MoveTests." + UUID().uuidString, defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let address = try CompanionAddress(TestHome.server), gym = HomeGymClient(baseURL: address.url, session: stub)
        let before = ##"{"version":1,"user":{"profile":"sam"},"profiles":[{"key":"alex","name":"Alex","color":"#102030"},{"key":"sam","name":"Sam"}]}"##
        let after = #"""
        {"version":1,"user":{"profile":"p000000000000000000000000000000b"},"rideFeed":true,"gym":true,"people":1,"timeZone":"America/Winnipeg","profiles":[
          {"key":"p000000000000000000000000000000a","name":"Alex","color":"#102031","icloud":"Alex","bikeSlot":0,"tonalSlot":0},
          {"key":"p000000000000000000000000000000b","name":"Sam","icloud":"Sam","bikeSlot":1,"tonalSlot":1}]}
        """#
        func directory(_ answer: String) async throws -> HouseholdDirectory { stub.reply(answer); return try await gym.directory(for: gym.me()) }
        let old = try await directory(before), new = try await directory(after)

        // As the app has it from its first server.
        old.save(in: defaults)
        defaults.set(TestHome.server, forKey: CompanionAddress.serverKey)
        for key in ["rider", "watch.owner", "health-tonal-owner"] { defaults.set("Sam", forKey: key) }
        let worn = WatchProfile.Selection(scope: old.scope, ownerID: "Sam", changed: Date(timeIntervalSince1970: 1_790_000_000))
        let ledger = try JSONEncoder().encode([old.riders[1]]), ride = try JSONEncoder().encode(old.riders)

        for (now, then) in [(new, old), (old, new)] {
            XCTAssertEqual(now.scope, then.scope)
            XCTAssertEqual(now.riders.map(\.id), ["Alex", "Sam"], "two people, never four")
            XCTAssertEqual(Set(now.riders + then.riders).count, 2)
            XCTAssertTrue(now.isOwn)
            XCTAssertTrue(now.riders.allSatisfy { $0.isSeeded && $0.partner.isSeeded })
            XCTAssertEqual(now.rider(id: now.suggestedID), .sam)
            XCTAssertFalse(now.onlyLooksDiffer(from: then), "everything is asked for again under the new keys")
            now.save(in: defaults)
            for key in ["rider", "watch.owner", "health-tonal-owner"] {
                XCTAssertEqual(HouseholdDirectory.savedRider(key, in: defaults)?.profileKey, now.riders[1].profileKey, key)
            }
            XCTAssertEqual(worn.resolve(in: now), .sam)
            let watch = WatchProfile(directory: now, selection: worn, automatic: true)
            XCTAssertEqual(try JSONDecoder().decode(WatchProfile.self, from: JSONEncoder().encode(watch)).owner?.id, "Sam")
            // The lock's bank, the pairing and the saved rides hold a person as they were then.
            XCTAssertEqual(try JSONDecoder().decode([Rider].self, from: ledger).map { now.rider(id: $0.id) }, [.sam])
            XCTAssertEqual(try JSONDecoder().decode([Rider].self, from: ride), now.riders)
        }
        XCTAssertEqual(new.riders.map(\.profileKey), ["p000000000000000000000000000000a", "p000000000000000000000000000000b"])
        XCTAssertEqual(new.riders.map(\.color), [0x102031, Rider.sam.color], "a color the server has, else the one from before")
        // In the race they keep their months, and an older app's words for them.
        stub.reply(#"{"settings":{"race":{"counts":"move","months":[{"from":"2026-12","counts":"move"}]},"move":[{"rider":"p000000000000000000000000000000b","month":"2026-12","calories":900,"at":1798000000000}]},"items":[]}"#)
        let feed = try await gym.rideFeed(for: new)
        XCTAssertEqual(feed.settings.move.total(.sam, in: "2026-12")?.calories, 900)
        XCTAssertEqual(MoveMonths.Total(rider: "Sam", title: "2026-12", body: "900", at: Date(timeIntervalSince1970: 1_798_000_000))?.rider, new.riders[1])
    }

    func testARidesChartAndItsCreditComeFromTheServer() async throws {
        stub.reply(account)
        let directory = try await client.directory(for: client.me())
        stub.reply(#"""
        {"items":[{"id":"a-1","rider":"p_2","durationMs":600000,"completedAt":"2026-12-12T12:00:00Z","trace":true,"pointEstimate":523},
                  {"id":"b-2","rider":"p_2","durationMs":600000,"completedAt":"2026-12-11T12:00:00Z"}]}
        """#)
        let rides = try await client.rideFeed(for: directory).rides
        XCTAssertEqual(rides.map(\.trace), [true, nil])
        XCTAssertEqual(rides.map(\.racePoints), [523, 0])
        XCTAssertEqual(try JSONDecoder().decode([HouseholdRide].self, from: JSONEncoder().encode(rides)), rides)
        stub.reply(#"{"trace":"AQID"}"#)
        let trace = try await client.trace(ride: "a-1")
        XCTAssertEqual(trace, Data([1, 2, 3]))
        XCTAssertEqual(stub.last?.url?.path, "/gym/v1/rides/a-1/trace")
        stub.reply(#"{"error":"none"}"#, status: 404)
        let none = try await client.trace(ride: "b-2")
        XCTAssertNil(none)
    }

    func testBackgroundLaunchDoesNotRestoreAnAssignmentForAnotherServer() throws {
        let suite = "RideCore.DirectoryTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertNil(CompanionAddress.stored(in: defaults))
        defaults.set("Alex", forKey: "rider")
        defaults.set(true, forKey: "profileChosen")
        XCTAssertEqual(CompanionAddress.stored(in: defaults), TestHome.server)
        XCTAssertEqual(HouseholdDirectory.savedRider("rider", in: defaults), .alex)
        defaults.set(address.url.absoluteString, forKey: CompanionAddress.serverKey)
        XCTAssertNil(HouseholdDirectory.savedRider("rider", in: defaults))
        let me = try JSONDecoder().decode(GymMe.self, from: Data(account.utf8))
        let cached = try HouseholdDirectory(account: me, address: address)
        cached.save(in: defaults)
        let wearer = try XCTUnwrap(cached.riders.first)
        defaults.set(wearer.id, forKey: "watch.owner")
        XCTAssertEqual(HouseholdDirectory.savedRider("watch.owner", in: defaults), wearer)
        defaults.set("https://club.example/other", forKey: CompanionAddress.serverKey)
        XCTAssertNil(HouseholdDirectory.cached(in: defaults))
        XCTAssertNil(HouseholdDirectory.savedRider("watch.owner", in: defaults))
        defaults.set("Alex", forKey: "watch.owner")
        XCTAssertNil(HouseholdDirectory.savedRider("watch.owner", in: defaults))
    }

    func testDisconnectDoesNotRestoreAccessWhenTheWatchComesBackOnline() throws {
        let suite = "RideCore.Disconnect." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let address = try CompanionAddress(TestHome.server)
        let owner = try XCTUnwrap(Rider.allCases.first)
        let selection = WatchProfile.Selection(scope: address.scope, ownerID: owner.id)
        var me = GymMe.empty
        me.profiles = [GymProfile(key: owner.profileKey, name: owner.name)]
        let account = try HouseholdDirectory(account: me, address: address, accessID: UUID())
        account.save(in: defaults)
        defaults.set(address.url.absoluteString, forKey: CompanionAddress.serverKey)
        defaults.set(account.accessID?.uuidString, forKey: CompanionAddress.accessKey)
        defaults.set(true, forKey: "profileChosen")
        defaults.set(owner.id, forKey: "rider")
        defaults.set(owner.id, forKey: "watch.owner")
        defaults.set(try JSONEncoder().encode(selection), forKey: WatchProfile.selectionKey)
        defaults.set("existing workouts", forKey: "rides")
        XCTAssertNil(HouseholdDirectory.disconnected(in: defaults))
        let empty = HouseholdDirectory.disconnect(from: address, in: defaults)
        XCTAssertNil(CompanionAddress.stored(in: defaults))
        XCTAssertNil(defaults.object(forKey: CompanionAddress.accessKey))
        XCTAssertNil(defaults.data(forKey: WatchProfile.selectionKey))
        XCTAssertNil(HouseholdDirectory.cached(in: defaults))
        XCTAssertNil(HouseholdDirectory.savedRider("watch.owner", in: defaults))
        XCTAssertEqual(defaults.string(forKey: "rides"), "existing workouts")
        let restored = try XCTUnwrap(HouseholdDirectory.disconnected(in: defaults))
        XCTAssertEqual(restored, empty)
        XCTAssertEqual(restored.scope, address.scope)
        XCTAssertFalse(restored.ridesFromCloud)
        XCTAssertNil(restored.coachAddress)
        XCTAssertNil(restored.accessID)
        XCTAssertTrue(restored.riders.isEmpty)
        var applied = WatchProfile(directory: restored, selection: selection, automatic: true)
        XCTAssertFalse(applied.accept(selection))
        XCTAssertNil(applied.owner)
        account.save(in: defaults)
        XCTAssertNil(HouseholdDirectory.disconnected(in: defaults))
    }

    #if os(watchOS)
    func testWatchDirectoryMustMatchThePairedContextWithoutAServerURL() throws {
        let suite = "RideCore.WatchDirectory." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let me = try JSONDecoder().decode(GymMe.self, from: Data(account.utf8))
        let directory = try HouseholdDirectory(account: me, address: address)
        directory.save(in: defaults)
        XCTAssertNil(HouseholdDirectory.cached(in: defaults))
        let phone = WatchProfile(directory: directory, selection: nil, automatic: true)
        defaults.set(try JSONEncoder().encode(phone), forKey: WatchProfile.contextKey)
        XCTAssertEqual(HouseholdDirectory.cached(in: defaults), directory)
        try HouseholdDirectory(account: me, address: CompanionAddress("https://another.example")).save(in: defaults)
        XCTAssertNil(HouseholdDirectory.cached(in: defaults))
    }
    #endif

    func testAProfileWithoutWritePermissionsIsReadOnlyAndLabelsStayDistinct() async throws {
        stub.reply(#"{"version":1,"user":{},"profiles":[{"key":"K1","name":" "},{"key":"K2","name":"K1"},{"key":"K3"}]}"#)
        let me = try await client.me()
        XCTAssertFalse(me.profiles.contains(where: \.canWrite))
        let directory = try HouseholdDirectory(account: me, address: address)
        XCTAssertEqual(directory.riders.map(\.name), ["K1 (K1)", "K1 (K2)", "K3"])
        XCTAssertFalse(try HouseholdDirectory(account: .empty, address: CompanionAddress(TestHome.server)).ridesFromCloud)
    }

    func testExplicitRevocationAndOfflineAreDifferent() {
        for code in [401, 403] {
            XCTAssertTrue(HomeGymError.server(status: code, message: "Denied").isDenied)
        }
        XCTAssertFalse(HomeGymError.offline.isDenied)
        XCTAssertFalse(HomeGymError.server(status: 503, message: "Please retry").isDenied)
        XCTAssertFalse(HomeGymError.server(status: 404, message: "Unsupported").isDenied)
    }

    func testTokenIsScopedToAuthenticatedRequestsAndNeverTravelsWithTheDirectory() async throws {
        let synthetic = "hgc_" + String(repeating: "T", count: 43)
        let tokenClient = try HomeGymClient(authorizing: address, token: synthetic, session: stub)
        let response = account.replacingOccurrences(of: #""profile":"p_2""#, with: #""profile":"p_2","via":"token""#)
        stub.reply(response)
        let me = try await tokenClient.me()
        let directory = try tokenClient.directory(for: me)
        XCTAssertTrue(stub.last?.value(forHTTPHeaderField: "Authorization") == "Bearer " + synthetic)
        XCTAssertFalse(directory.ridesFromCloud)
        XCTAssertNotNil(directory.accessID)
        let watch = WatchProfile(directory: directory, selection: nil, automatic: true)
        let data = try JSONEncoder().encode(watch)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains(synthetic))
        stub.reply("asset")
        let picture = try await tokenClient.assetData("mv1", size: 60)
        XCTAssertEqual(picture, Data("asset".utf8))
        XCTAssertEqual(stub.last?.url?.absoluteString, "https://club.example/gym/v1/assets/mv1?w=120&h=120")
        XCTAssertEqual(stub.last?.value(forHTTPHeaderField: "Accept"), "image/png")
        XCTAssertTrue(stub.last?.value(forHTTPHeaderField: "Authorization") == "Bearer " + synthetic)

        stub.reset()
        do {
            _ = try await client.rideFeed(for: directory)
            XCTFail("A connection with different access must not load the token holder's rides.")
        } catch let failure as HomeGymError { XCTAssertEqual(failure, .badAddress) }
        XCTAssertNil(stub.last)
        let suite = "RideCore.TokenTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(address.url.absoluteString, forKey: CompanionAddress.serverKey)
        defaults.set(directory.accessID?.uuidString, forKey: CompanionAddress.accessKey)
        directory.save(in: defaults)
        XCTAssertEqual(HouseholdDirectory.cached(in: defaults), directory)
        defaults.set(UUID().uuidString, forKey: CompanionAddress.accessKey)
        XCTAssertNil(HouseholdDirectory.cached(in: defaults))
    }

    func testRejectsIgnoredTokensMalformedHeadersAndPlainHTTP() throws {
        let synthetic = "hgc_" + String(repeating: "Q", count: 43)
        let plain = try CompanionAddress("http://127.0.0.1:8081")
        XCTAssertThrowsError(try HomeGymClient(authorizing: plain, token: synthetic))
        for value in ["", "short", synthetic + "\n", "hgc_" + String(repeating: " ", count: 43)] {
            XCTAssertThrowsError(try HomeGymClient(authorizing: address, token: value))
        }
        let authorized = try HomeGymClient(authorizing: address, token: synthetic)
        let networkAccount = try JSONDecoder().decode(GymMe.self, from: Data(account.utf8))
        XCTAssertThrowsError(try authorized.directory(for: networkAccount))
        XCTAssertNil(stub.last)
    }
}
