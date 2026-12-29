import XCTest
@testable import RideCore

final class LockPolicyTests: HomeTestCase {
    func testBankReadsFollowTheFileEvenWhenItsLengthDoesNotChange() throws {
        let now = Date(timeIntervalSince1970: 1_797_700_000)
        var bank = EarnedTime(owner: .alex, now: now)
        bank.credit([.steps(1000, on: now)], now: now)
        let original = LockState(enabled: true, ledger: bank)
        var decoder = LockStateDecoder()
        let saved = try JSONEncoder().encode(original)
        var local = try XCTUnwrap(decoder.decode(saved))
        local.enabled = false
        XCTAssertEqual(decoder.decode(saved), original, "an unsaved mutation must stay local")

        var changed = original
        changed.ledger.credit([.steps(1100, on: now)], now: now)
        let replacement = try JSONEncoder().encode(changed)
        XCTAssertEqual(replacement.count, saved.count)
        XCTAssertNotEqual(changed.ledger.balance, original.ledger.balance)
        XCTAssertEqual(decoder.decode(replacement), changed)
        XCTAssertNil(decoder.decode(Data(replacement.dropLast())), "corrupt bytes must allow the fallback read")
        XCTAssertEqual(decoder.decode(saved), original)
    }

    private func token(_ name: String) -> Data { Data(name.utf8) }
    private func policy(_ change: (inout LockPolicy) -> Void = { _ in }) -> LockPolicy {
        var policy = LockPolicy(enabled: true, owner: .alex,
                                locked: LockedSet(apps: [token("a"), token("b")], categories: [token("social")], sites: [token("news")]),
                                alwaysOpen: [token("messages")])
        policy.settings.capMinutes = 180   // a 3-hour limit to raise and lower (the default is none)
        change(&policy)
        return policy
    }
    private func weakenings(_ change: (inout LockPolicy) -> Void) -> [LockPolicy.Weakening] {
        LockPolicy.weakenings(from: policy(), to: policy(change))
    }

    func testWhatNeedsThePartnerCode() {
        // Removing an app, category or website; raising a rate or the cap; raising the emergency-pass minutes; turning the
        // lock off.
        XCTAssertEqual(weakenings { $0.locked.apps.remove(self.token("a")) }, [.removedApps(1)])
        XCTAssertEqual(weakenings { $0.locked.apps = [] }, [.removedApps(2)])
        XCTAssertEqual(weakenings { $0.locked.categories = [] }, [.removedCategories(1)])
        XCTAssertEqual(weakenings { $0.locked.sites = [] }, [.removedSites(1)])
        XCTAssertEqual(weakenings { $0.settings.perTensionMinute = 6 }, [.raisedRate(.tension)])
        XCTAssertEqual(weakenings { $0.settings.perBikeMile = 1.5 }, [.raisedRate(.bike)])
        XCTAssertEqual(weakenings { $0.settings.perThousandSteps = 12 }, [.raisedRate(.steps)])
        XCTAssertEqual(weakenings { $0.settings.perWorkoutMinute = 2 }, [.raisedRate(.workout)])
        XCTAssertEqual(weakenings { $0.settings.capMinutes = 240 }, [.raisedCap])
        XCTAssertEqual(weakenings { $0.settings.capMinutes = 0 }, [.removedCap], "no limit is the loosest limit")
        XCTAssertEqual(weakenings { $0.settings.carryOver = true }, [.carriesOver], "keeping unused time overnight loosens it")
        XCTAssertEqual(weakenings { $0.settings.emergencyMinutes = 10 }, [.raisedEmergency])
        XCTAssertEqual(weakenings { $0.enabled = false }, [.lockOff])
    }

    func testOtherWaysToWeakenItAreGuardedToo() {
        XCTAssertEqual(weakenings { $0.alwaysOpen.insert(self.token("games")) }, [.addedAlwaysOpen(1)])
        XCTAssertEqual(weakenings { $0.owner = .sam }, [.changedOwner])
        XCTAssertTrue(LockPolicy.unpairingNeedsCode(lockOn: true, paired: true))
        XCTAssertFalse(LockPolicy.unpairingNeedsCode(lockOn: false, paired: true))
        XCTAssertFalse(LockPolicy.unpairingNeedsCode(lockOn: true, paired: false))
    }

    func testMakingItStricterNeedsNoCode() {
        XCTAssertEqual(weakenings { $0.locked.apps.insert(self.token("c")) }, [])
        XCTAssertEqual(weakenings { $0.locked.categories.insert(self.token("games")) }, [])
        XCTAssertEqual(weakenings { $0.locked.sites.insert(self.token("video")) }, [])
        XCTAssertEqual(weakenings { $0.settings.perTensionMinute = 4 }, [])
        XCTAssertEqual(weakenings { $0.settings.perBikeMile = 0 }, [])
        XCTAssertEqual(weakenings { $0.settings.perThousandSteps = 5 }, [])
        XCTAssertEqual(weakenings { $0.settings.perWorkoutMinute = 0.5 }, [])
        XCTAssertEqual(weakenings { $0.settings.capMinutes = 120 }, [])
        XCTAssertEqual(LockPolicy.weakenings(from: policy { $0.settings.capMinutes = 0 }, to: policy()), [], "setting a limit where there was none")
        XCTAssertEqual(LockPolicy.weakenings(from: policy { $0.settings.carryOver = true }, to: policy()), [], "each day starting at zero again")
        XCTAssertEqual(weakenings { $0.settings.emergencyMinutes = 0 }, [])
        XCTAssertEqual(weakenings { $0.alwaysOpen = [] }, [])
        XCTAssertEqual(weakenings { _ in }, [])
    }

    func testSwappingAnAppIsStillARemoval() {
        // One app out, another in: the count is the same but something got unlocked.
        XCTAssertEqual(weakenings { $0.locked.apps = [self.token("a"), self.token("z")] }, [.removedApps(1)])
    }

    func testSeveralChangesAtOnceListEachOne() {
        let found = weakenings {
            $0.enabled = false; $0.locked.apps = []; $0.settings.capMinutes = 300; $0.settings.perBikeMile = 2
            $0.settings.perTensionMinute = 1    // a stricter change riding along doesn't excuse the rest
        }
        XCTAssertEqual(found, [.lockOff, .removedApps(2), .raisedRate(.bike), .raisedCap])
        XCTAssertFalse(found.map(\.text).contains(""))
    }

    func testNothingIsGuardedWhileTheLockIsOff() {
        var off = policy(); off.enabled = false
        var looser = off
        looser.locked = LockedSet(); looser.settings.capMinutes = 720; looser.owner = .sam
        XCTAssertEqual(LockPolicy.weakenings(from: off, to: looser), [])
        var on = looser; on.enabled = true
        XCTAssertEqual(LockPolicy.weakenings(from: off, to: on), [], "turning it on is never a weakening")
    }

    func testTheCodeIsAskedForOnlyOncePaired() {
        let old = policy()
        let looser = policy { $0.enabled = false }
        XCTAssertTrue(LockPolicy.needsPartnerCode(from: old, to: looser, paired: true))
        XCTAssertFalse(LockPolicy.needsPartnerCode(from: old, to: looser, paired: false), "no partner phone yet: no code exists to ask for")
        XCTAssertFalse(LockPolicy.needsPartnerCode(from: old, to: policy { $0.settings.capMinutes = 60 }, paired: true))
    }

    func testLockedSetWords() {
        XCTAssertEqual(LockedSet().summary, "Nothing yet")
        XCTAssertTrue(LockedSet().isEmpty)
        XCTAssertEqual(policy().locked.summary, "2 apps, 1 category, 1 website")
        XCTAssertEqual(LockedSet(apps: [token("a")], categories: [token("x"), token("y")]).summary, "1 app, 2 categories")
    }
}
