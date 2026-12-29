import XCTest
@testable import RideCore

final class LockStoreTests: HomeTestCase {
    private let central: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Winnipeg")!
        return calendar
    }()
    private func at(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
    /// A Monday, 4 pm.
    private var now: Date { at("2026-11-23T22:00:00Z") }

    /// Unlocks by the clock, 5 app minutes per minute under tension, no limit, no carry-over.
    private var settings: EarnSettings {
        var settings = EarnSettings()
        settings.countsUse = false
        settings.perTensionMinute = 5
        settings.capMinutes = 0
        settings.carryOver = false
        return settings
    }

    /// A bank with `minutes` in it, earned by a lift that ended at `when`.
    private func bank(_ minutes: Int, at when: Date? = nil, settings: EarnSettings? = nil) -> EarnedTime {
        let when = when ?? now
        var ledger = EarnedTime(owner: .alex, settings: settings ?? self.settings, now: when, calendar: central)
        ledger.credit([.lift(id: "a", title: "a", tensionSeconds: Double(minutes) * 12, ended: when)], now: when, calendar: central)
        return ledger
    }

    private func defaults() -> UserDefaults {
        let name = "LockStoreTests-\(UUID().uuidString)"
        addTeardownBlock { UserDefaults(suiteName: name)?.removePersistentDomain(forName: name) }
        return UserDefaults(suiteName: name)!
    }

    // MARK: The lock file and a lock-screen press

    /// A store in a fresh folder, with a defaults domain of its own for the copy.
    private func makeStore() throws -> (store: LockStore, folder: URL) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("LockStoreTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let copy = defaults()
        addTeardownBlock {
            chmod(folder.path, 0o755)
            try? FileManager.default.removeItem(at: folder)
        }
        return (LockStore(url: folder.appendingPathComponent("applock-state-v1.json"), copy: copy), folder)
    }

    /// The folder refuses writes from here on, as a full disk would.
    private func refuseWrites(_ folder: URL) throws {
        chmod(folder.path, 0o555)
        let probe = folder.appendingPathComponent("probe")
        if (try? Data([1]).write(to: probe)) != nil {
            try? FileManager.default.removeItem(at: probe)
            chmod(folder.path, 0o755)
            throw XCTSkip("this account can write into a read-only folder (root), so a failed write can't be made here")
        }
    }

    private func copied(_ store: LockStore) -> LockState? {
        store.copy?.data(forKey: LockStore.copyKey).flatMap { try? JSONDecoder().decode(LockState.self, from: $0) }
    }

    /// LockAction's press: a 15-minute unlock out of the bank, saved.
    private func pressUnlock(_ store: LockStore) -> (before: LockState?, saved: LockState?, opened: Bool) {
        var before: LockState?
        var opened: EarnedTime.Window?
        let saved = store.change {
            before = $0
            opened = try? $0.ledger.unlock(seconds: 900, now: self.now, calendar: self.central)
        }.state
        return (before, saved, opened != nil)
    }

    func testAChangeThatLandsIsInTheFileAndTheCopy() throws {
        let (store, _) = try makeStore()
        store.create(LockState(enabled: true, ledger: bank(30)))
        let made = store.change { _ = try? $0.ledger.unlock(seconds: 900, now: self.now, calendar: self.central) }
        XCTAssertTrue(made.landed)
        XCTAssertEqual(made.state?.ledger.balance, 900)
        XCTAssertEqual(store.load(), made.state)
        XCTAssertEqual(copied(store), made.state)
        // A change that changes nothing has nothing to save.
        XCTAssertTrue(store.change { _ in }.landed)
        XCTAssertEqual(LockStore(url: nil, copy: nil).change { _ in }.landed, false)
    }

    func testAFailedWriteComesBackAsWhatIsSaved() throws {
        let (store, folder) = try makeStore()
        store.create(LockState(enabled: true, ledger: bank(30)))
        let saved = store.load()
        try refuseWrites(folder)
        let press = pressUnlock(store)
        XCTAssertTrue(press.opened)                     // worked out in memory…
        XCTAssertEqual(press.saved, saved)              // …but the answer is what a read sees
        XCTAssertFalse(store.change { _ = try? $0.ledger.unlock(seconds: 900, now: self.now, calendar: self.central) }.landed)
        XCTAssertEqual(store.load(), saved)
        XCTAssertEqual(copied(store), saved)            // and the copy still matches the file
    }

    func testWithNoFileTheCopyTakesTheChange() throws {
        let (store, folder) = try makeStore()
        store.create(LockState(enabled: true, ledger: bank(30)))
        try FileManager.default.removeItem(at: store.url!)
        try refuseWrites(folder)
        let made = store.change { _ = try? $0.ledger.unlock(seconds: 900, now: self.now, calendar: self.central) }
        XCTAssertTrue(made.landed)                      // reads go to the copy, and the copy has it
        XCTAssertEqual(made.state?.ledger.balance, 900)
        XCTAssertEqual(store.load(), made.state)
    }

    /// What a press did: the answer, whether the lock screens came down, in what order follow and lower ran.
    private func relock(_ store: LockStore, _ press: (before: LockState?, saved: LockState?, opened: Bool),
                        relocks: Bool, meanwhile: () -> Void = {}) -> (lowered: Bool, calls: [String]) {
        var calls: [String] = []
        let answer = store.lowerIfRelocked(before: press.before!, saved: press.saved, now: now, follow: { _, _ in
            calls.append("follow")
            let state = store.load()
            meanwhile()
            return (state, relocks)
        }, lower: { calls.append("lower") })
        XCTAssertEqual(answer, calls.contains("lower"))
        return (answer, calls)
    }

    func testAPressLowersTheLockScreensOnlyOnceARelockIsSet() throws {
        let (store, _) = try makeStore()
        store.create(LockState(enabled: true, ledger: bank(30)))
        let press = pressUnlock(store)
        XCTAssertTrue(press.opened)
        XCTAssertEqual(relock(store, press, relocks: true).calls, ["follow", "lower"])
        XCTAssertEqual(store.load()?.ledger.balance, 900)
        XCTAssertTrue(store.load()?.ledger.isOpen(at: now) ?? false)
    }

    func testAPressWhoseWriteFailedLeavesTheLockScreensUp() throws {
        let (store, folder) = try makeStore()
        store.create(LockState(enabled: true, ledger: bank(30)))
        try refuseWrites(folder)
        let press = pressUnlock(store)
        XCTAssertTrue(press.opened)
        XCTAssertEqual(relock(store, press, relocks: false).calls, ["follow"])
        XCTAssertFalse(store.load()?.ledger.isOpen(at: now) ?? true)
    }

    func testAnUnlockScreenTimeSetNoRelockForIsTakenBack() throws {
        let (store, _) = try makeStore()
        store.create(LockState(enabled: true, ledger: bank(30)))
        let start = store.load()
        let press = pressUnlock(store)
        XCTAssertEqual(relock(store, press, relocks: false).calls, ["follow"])
        XCTAssertEqual(store.load(), start)             // nothing spent, nothing open
        XCTAssertEqual(copied(store), start)
    }

    func testAnUnlockChangedElsewhereIsNotTakenBack() throws {
        let (store, _) = try makeStore()
        store.create(LockState(enabled: true, ledger: bank(30)))
        let press = pressUnlock(store)
        // The app banks a lift between Screen Time's refusal and the take-back: that isn't this press's to undo.
        let result = relock(store, press, relocks: false) {
            store.change { $0.ledger.credit([.lift(id: "b", title: "b", tensionSeconds: 60, ended: self.now)], now: self.now, calendar: self.central) }
        }
        XCTAssertEqual(result.calls, ["follow"])
        XCTAssertEqual(store.load()?.ledger.balance, 900 + 300)
        XCTAssertTrue(store.load()?.ledger.isOpen(at: now) ?? false)
    }

    func testClockFallbackFailureRefundsThePurchaseWithoutReusingAlarmNumbers() throws {
        let (store, _) = try makeStore()
        var counted = settings
        counted.countsUse = true
        store.create(LockState(enabled: true, ledger: bank(30, settings: counted)))
        let first = pressUnlock(store)
        var failedSet = 0
        let opened = store.lowerIfRelocked(before: first.before, saved: first.saved, now: now, follow: { _, time in
            let result = store.change { state in
                let fresh = state.ledger.remakeAlarms(now: time)!
                failedSet = fresh.set
                XCTAssertNotNil(state.ledger.countByClock(set: fresh.set, now: time))
            }
            return (result.state, false)
        }, lower: { XCTFail("No wake-up was scheduled") })
        XCTAssertFalse(opened)
        XCTAssertNil(store.load()?.ledger.window)
        XCTAssertEqual(store.load()?.ledger.balance, 1800)
        XCTAssertGreaterThan(try XCTUnwrap(pressUnlock(store).saved?.ledger.window?.meter?.set), failedSet)
    }

    func testConcurrentCloseWinsEvenWhenSchedulingSucceeded() throws {
        let (store, _) = try makeStore()
        store.create(LockState(enabled: true, ledger: bank(30)))
        let press = pressUnlock(store)
        let result = relock(store, press, relocks: true) {
            store.change { $0.ledger.lockNow(now: self.now, calendar: self.central) }
        }
        XCTAssertFalse(result.lowered)
        XCTAssertNil(store.load()?.ledger.window)
    }

    func testCreditBetweenPurchaseAndSchedulingSurvivesARefusal() throws {
        let (store, _) = try makeStore()
        store.create(LockState(enabled: true, ledger: bank(30)))
        let press = pressUnlock(store)
        let concurrent = store.change {
            $0.ledger.credit([.lift(id: "b", title: "b", tensionSeconds: 60, ended: self.now)], now: self.now, calendar: self.central)
        }
        XCTAssertFalse(relock(store, press, relocks: false).lowered)
        XCTAssertEqual(store.load(), concurrent.state)
    }

    func testWithTheLockTurnedOffThePressLowers() throws {
        let (store, _) = try makeStore()
        store.create(LockState(enabled: true, ledger: bank(30)))
        let press = pressUnlock(store)
        store.change { $0.enabled = false }             // turned off in the app meanwhile: nothing to lock again
        XCTAssertEqual(relock(store, press, relocks: false).calls, ["follow", "lower"])
    }

    // MARK: The bank

    func testALowerLimitSaysWhatItTrimmed() {
        var lower = settings
        lower.capMinutes = 15
        var on = bank(40)
        on.apply(lower, now: now.addingTimeInterval(60), calendar: central)
        XCTAssertEqual(on.balance, 900)
        XCTAssertEqual(on.entries.last?.title, EarnedTime.Entry.trimTitle)
        XCTAssertEqual(on.entries.last?.seconds, -1500)
        XCTAssertEqual(on.today(now: now.addingTimeInterval(60), calendar: central).reduce(0) { $0 + $1.seconds }, on.balance)
    }

    func testALowerLimitAfterMidnightTrimsNothingThatWasAlreadyGone() {
        // The app left open across midnight; the limit lowered at 00:05 before anything began the new day.
        let evening = central.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 23))!
        let after = central.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 0, minute: 5))!
        var lower = settings
        lower.capMinutes = 15
        var ledger = bank(40, at: evening)
        ledger.apply(lower, now: after, calendar: central)
        ledger.settle(now: after.addingTimeInterval(60), calendar: central)
        XCTAssertEqual(ledger.balance, 0)
        XCTAssertEqual(ledger.entries.last?.title, "Yesterday’s unused time")
        XCTAssertEqual(ledger.entries.last?.seconds, -2400)
        XCTAssertFalse(ledger.entries.contains { $0.title == EarnedTime.Entry.trimTitle })
    }

    func testAnAbsurdCountBanksAtMostTheMostEarned() {
        var ledger = EarnedTime(owner: .alex, settings: settings, now: now, calendar: central)
        ledger.credit([.steps(1e20, on: now, calendar: central)], now: now, calendar: central)
        XCTAssertEqual(ledger.balance, Int(EarnedTime.mostEarned))
        XCTAssertEqual(ledger.credit([.steps(1e20, on: now, calendar: central)], now: now, calendar: central), 0)
    }

    func testSettingsReadFromAFileStayInsideWhatTheScreenOffers() throws {
        let state = LockState(enabled: true, ledger: EarnedTime(owner: .alex, now: now, calendar: central))
        var object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(state)) as! [String: Any]
        var ledger = object["ledger"] as! [String: Any]
        var saved = ledger["settings"] as! [String: Any]
        saved["perTensionMinute"] = 5000
        saved["emergencyMinutes"] = 600
        saved["perWorkoutMinute"] = 100_000
        saved["capMinutes"] = 5
        ledger["settings"] = saved
        object["ledger"] = ledger
        let data = try JSONSerialization.data(withJSONObject: object)
        let on = try JSONDecoder().decode(LockState.self, from: data).ledger.settings
        XCTAssertEqual(on, on.clamped())
        XCTAssertEqual(on.emergencyMinutes, EarnSettings.emergencyRange.upperBound)
    }

    func testAWorkoutBanksTheSameInPartsAsWhole() {
        // Tension seconds a hair (6e-7) under a whole credit second, twice: crafted, real set times aren't this close.
        let rate = EarnSettings().secondsPerUnit(.tension)
        let first = (100 - 0.6e-6) / rate
        let both = first + (100 - 0.6e-6) / rate
        var settings = self.settings
        settings.carryOver = true
        var once = EarnedTime(owner: .alex, settings: settings, now: now, calendar: central)
        let whole = once.credit([.lift(id: "p", title: "p", tensionSeconds: both, ended: now)], now: now, calendar: central)
        var parts = EarnedTime(owner: .alex, settings: settings, now: now, calendar: central)
        let a = parts.credit([.lift(id: "p", title: "p", tensionSeconds: first, ended: now)], now: now, calendar: central)
        let b = parts.credit([.lift(id: "p", title: "p", tensionSeconds: both, ended: now)], now: now.addingTimeInterval(60), calendar: central)
        XCTAssertEqual(whole, a + b)
    }

    func testAnInviteIsHandedOutOnlyIfItReadsBack() throws {
        // This key's two checksums agree in the 20 bits the text carries: its invite can't be read on the other phone.
        let unreadable = PartnerKey(bytes: Data([0xd5, 0xc9, 0x98, 0x28, 0x3f, 0xff, 0x70, 0xee, 0x29, 0x5a]))!
        let fine = PartnerKey(bytes: Data(repeating: 7, count: PartnerKey.byteCount))!
        var keys = [unreadable, fine]
        let invite = try XCTUnwrap(PartnerInvite.make(from: .alex, keys: { keys.removeFirst() }))
        XCTAssertEqual(invite.key, fine)
        XCTAssertEqual(PartnerInvite(text: invite.text, members: Rider.allCases), invite)
        XCTAssertNil(PartnerInvite.make(from: .unassigned))
    }

    func testTheLockedReceiptCountsOnlyItsOwnUnlock() {
        // The clock corrected backwards between a banked unlock and a partner code: the partner time took nothing.
        let t = now
        var ledger = bank(5, at: t.addingTimeInterval(-600))
        _ = try? ledger.unlock(seconds: 300, now: t.addingTimeInterval(0.5), calendar: central)
        ledger.lockNow(now: t.addingTimeInterval(2.75), calendar: central)
        ledger.partnerUnlock(seconds: 900, now: t.addingTimeInterval(-89.875), calendar: central)
        let before = ledger
        ledger.lockNow(now: t.addingTimeInterval(-59.625), calendar: central)
        let on = ledger.receipt(since: before, now: t.addingTimeInterval(-59.625), calendar: central)
        XCTAssertEqual(on?.used, 0)
        XCTAssertEqual(on?.free, true)
    }

    func testAReceiptCountsFromTheLineThatOpenedItEvenAtOneInstant() {
        // Presses at one instant (no press here can do that: each takes its own Date()), where dates can't tell the
        // unlocks apart. The window names its opening line, so each receipt is still its own.
        // An unlock, a partner code and more time: one unlock, with free time in it.
        var one = bank(30)
        _ = try? one.unlock(seconds: 300, now: now, calendar: central)
        one.partnerUnlock(seconds: 900, now: now, calendar: central)
        _ = try? one.unlock(seconds: 300, now: now, calendar: central)
        var before = one
        one.lockNow(now: now.addingTimeInterval(30), calendar: central)
        let all = one.receipt(since: before, now: now.addingTimeInterval(30), calendar: central)
        XCTAssertEqual(all?.free, true)
        XCTAssertEqual(all?.used, 0)                    // the 30 s came out of the partner minutes, used first
        // A partner code locked again at once (nothing to give back, so no line says it ended), then a banked unlock.
        var two = bank(30)
        two.partnerUnlock(seconds: 900, now: now, calendar: central)
        two.lockNow(now: now, calendar: central)
        _ = try? two.unlock(seconds: 300, now: now, calendar: central)
        before = two
        two.lockNow(now: now.addingTimeInterval(30), calendar: central)
        let banked = two.receipt(since: before, now: now.addingTimeInterval(30), calendar: central)
        XCTAssertEqual(banked?.free, false)
        XCTAssertEqual(banked?.used, 30)
        // A banked unlock locked again at once (all of it back), then a partner code: that took nothing.
        var three = bank(30)
        _ = try? three.unlock(seconds: 300, now: now, calendar: central)
        three.lockNow(now: now, calendar: central)
        three.partnerUnlock(seconds: 900, now: now, calendar: central)
        before = three
        three.lockNow(now: now.addingTimeInterval(30), calendar: central)
        XCTAssertEqual(three.receipt(since: before, now: now.addingTimeInterval(30), calendar: central)?.used, 0)
    }

    func testAWindowFromAnOlderBuildStillGetsItsOwnReceipt() throws {
        // Saved before windows named their opening line: the last opening line at its start is used instead.
        var ledger = bank(30)
        _ = try? ledger.unlock(seconds: 300, now: now, calendar: central)
        var object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(ledger)) as! [String: Any]
        var window = object["window"] as! [String: Any]
        XCTAssertNotNil(window.removeValue(forKey: "opener"))
        object["window"] = window
        var old = try JSONDecoder().decode(EarnedTime.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertNil(old.window?.opener)
        let before = old
        old.lockNow(now: now.addingTimeInterval(60), calendar: central)
        XCTAssertEqual(old.receipt(since: before, now: now.addingTimeInterval(60), calendar: central)?.used, 60)
    }
}
