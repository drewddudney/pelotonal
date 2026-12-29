import XCTest
@testable import RideCore

/// An unlock that counts use: N minutes of an unlock are N minutes spent in the locked apps, counted by Apple's Screen
/// Time alarms and checked against the clock, because on iOS 26 those alarms can fire early. And the "Use Now" lengths,
/// which are the person's to set.
final class UseMeterTests: HomeTestCase {
    private let central: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Winnipeg")!
        return calendar
    }()
    private func at(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
    /// A Monday, 4 pm.
    private var start: Date { at("2026-11-23T22:00:00Z") }
    private func after(_ seconds: Double) -> Date { start.addingTimeInterval(seconds) }
    private func marks(to last: Int) -> [Int] { Array(stride(from: 60, through: last, by: 60)) }

    /// A bank holding `minutes`, on today's deal (use is counted) unless `settings` says otherwise.
    private func bank(minutes: Double = 60, _ settings: EarnSettings = EarnSettings()) -> EarnedTime {
        var bank = EarnedTime(owner: .alex, settings: settings, now: start, calendar: central)
        bank.credit([.lift(id: "a", title: "Pull Progression", tensionSeconds: minutes * 60 / settings.perTensionMinute, ended: start.addingTimeInterval(-600))],
                    now: start, calendar: central)
        return bank
    }
    private func meter(_ bank: EarnedTime, file: StaticString = #filePath, line: UInt = #line) throws -> EarnedTime.Meter {
        try XCTUnwrap(bank.window?.meter, "the unlock counts use", file: file, line: line)
    }
    /// The phone's alarms for `minutes` of honest use, starting `from` seconds into the test: one a minute, each a
    /// second after its mark. Returns the verdicts.
    @discardableResult
    private func use(_ bank: inout EarnedTime, minutes: Int, from: Double) throws -> [EarnedTime.UseVerdict] {
        let live = try meter(bank)
        let armed = live.armedAt.timeIntervalSince(start)
        let begin = max(from, armed)
        return (1...minutes).map { minute in
            bank.useAlarm(set: live.set, seconds: minute * 60, now: after(begin + Double(minute * 60) + 1), calendar: central)
        }
    }

    // MARK: Counting

    func testAnUnlockIsMinutesOfUseNotOfTheClock() throws {
        var bank = bank(minutes: 60)
        let window = try bank.unlock(seconds: 15 * 60, now: start, calendar: central)
        XCTAssertEqual(bank.balance, 45 * 60, "the bank pays for the whole unlock when it's made")
        let live = try XCTUnwrap(window.meter)
        XCTAssertEqual(live.allowance, 900)
        XCTAssertEqual(live.used, 0)
        XCTAssertEqual(live.lastMark, 900)
        XCTAssertEqual(live.alarms, marks(to: 1020), "an alarm at every minute of use, and two spare in case the last is lost")
        XCTAssertEqual(window.end, after(45 * 60), "open for three times its length by the clock at most")
        XCTAssertTrue(bank.isOpen(at: after(20 * 60)), "20 minutes on, with nothing used, it is still open: the clock alone would have closed it")
        XCTAssertEqual(bank.useLeft(at: after(20 * 60)), 900)
        XCTAssertEqual(bank.remaining(at: after(20 * 60)), 25 * 60, "…with 25 minutes to its latest end")

        // Five minutes in the apps, starting 20 minutes after the unlock.
        let verdicts = try use(&bank, minutes: 5, from: 20 * 60)
        XCTAssertEqual(verdicts.last, .counted(used: 300, left: 600), "the minutes count whenever they are spent")
        XCTAssertEqual(bank.useLeft(at: after(26 * 60)), 600)
    }

    func testEachAlarmMovesTheCountToItsMark() throws {
        var bank = bank(minutes: 60)
        try bank.unlock(seconds: 15 * 60, now: start, calendar: central)
        let set = try meter(bank).set
        XCTAssertEqual(bank.useAlarm(set: set, seconds: 60, now: after(61)), .counted(used: 60, left: 840))
        XCTAssertEqual(bank.useAlarm(set: set, seconds: 120, now: after(400)), .counted(used: 120, left: 780), "a minute of use can take any amount of clock")
        XCTAssertEqual(bank.useAlarm(set: set, seconds: 240, now: after(700)), .counted(used: 240, left: 660), "a missed alarm is made up by the next: the mark is the count")
        XCTAssertEqual(bank.useAlarm(set: set, seconds: 180, now: after(701)), .counted(used: 240, left: 660), "one that arrives late never moves the count back")
        XCTAssertEqual(bank.useLeft(at: after(702)), 660)
        XCTAssertEqual(try meter(bank).countedAt, after(700))
        XCTAssertEqual(try meter(bank).early, 0)
        XCTAssertEqual(bank.balance, 45 * 60, "nothing more is taken as it's used")
    }

    func testTheLastAlarmLocksTheApps() throws {
        var bank = bank(minutes: 60)
        try bank.unlock(seconds: 15 * 60, now: start, calendar: central)
        let verdicts = try use(&bank, minutes: 15, from: 0)
        XCTAssertEqual(verdicts[13], .counted(used: 840, left: 60))
        XCTAssertEqual(verdicts[14], .finished(used: 900))
        XCTAssertNil(bank.window, "all of it was used: the unlock is over")
        XCTAssertFalse(bank.isOpen(at: after(15 * 60 + 2)), "15 minutes of use, and it locks 30 minutes before the clock would have")
        XCTAssertEqual(bank.balance, 45 * 60, "and nothing comes back")
        XCTAssertFalse(bank.entries.contains { $0.kind == .refund })
    }

    func testALostLastAlarmIsMadeUpByASpare() throws {
        // Without the spares, one alarm that never came would leave the apps open to the unlock's latest end.
        var bank = bank(minutes: 60)
        try bank.unlock(seconds: 15 * 60, now: start, calendar: central)
        let set = try meter(bank).set
        try use(&bank, minutes: 14, from: 0)
        XCTAssertEqual(bank.useAlarm(set: set, seconds: 960, now: after(961), calendar: central), .finished(used: 900), "the 15:00 alarm never came; the 16:00 one ends it")
        XCTAssertNil(bank.window)
        XCTAssertEqual(bank.balance, 45 * 60)
    }

    func testWhatWasNotUsedGoesBackWhenItEnds() throws {
        var bank = bank(minutes: 60)
        try bank.unlock(seconds: 30 * 60, now: start, calendar: central)
        try use(&bank, minutes: 5, from: 0)
        XCTAssertEqual(bank.window?.end, after(90 * 60))
        XCTAssertFalse(bank.settle(now: after(89 * 60), calendar: central), "still open: 25 minutes of use left")
        XCTAssertEqual(bank.balance, 30 * 60)
        XCTAssertTrue(bank.settle(now: after(90 * 60), calendar: central), "its latest end: lock")
        XCTAssertNil(bank.window)
        XCTAssertEqual(bank.balance, 55 * 60, "the 25 minutes that were never used are back")
        let refund = try XCTUnwrap(bank.entries.last)
        XCTAssertEqual(refund.kind, .refund)
        XCTAssertEqual(refund.title, "Unused time")
        XCTAssertEqual(refund.seconds, 25 * 60)
        XCTAssertFalse(bank.settle(now: after(91 * 60), calendar: central))
        XCTAssertEqual(bank.balance, 55 * 60, "once")
    }

    func testAWakeUpThatComesALittleEarlyStillEndsIt() throws {
        var bank = bank(minutes: 60)
        try bank.unlock(seconds: 30 * 60, now: start, calendar: central)
        try use(&bank, minutes: 5, from: 0)
        XCTAssertFalse(bank.settle(now: after(90 * 60 - 100), slack: 90, calendar: central))
        XCTAssertTrue(bank.settle(now: after(90 * 60 - 80), slack: 90, calendar: central), "Apple's end-of-schedule warning can be early")
        XCTAssertEqual(bank.balance, 55 * 60, "and the unused part comes back all the same")
    }

    func testAnUnlockThatRanOutPaysBackBeforeTheNextIsPaidFor() throws {
        var bank = bank(minutes: 15)
        try bank.unlock(seconds: 15 * 60, now: start, calendar: central)
        XCTAssertEqual(bank.balance, 0)
        // Its latest end came and went with nobody looking (no wake-up settled it), and now "Use Now" is pressed.
        let again = try bank.unlock(seconds: 10 * 60, now: after(50 * 60), calendar: central)
        XCTAssertEqual(again.start, after(50 * 60))
        XCTAssertEqual(again.meter?.allowance, 600)
        XCTAssertEqual(bank.balance, 5 * 60, "the unused 15 came back first, and 10 of them went out again")
        XCTAssertNotEqual(again.meter?.set, 1, "a new unlock has a new set of alarms, so the old one's can't count for it")
    }

    func testALengthThatIsNotAWholeMinuteEndsAtItsLastWholeMinute() throws {
        // "All 22 minutes" of a bank holding 22:37. Screen Time isn't known to keep a threshold under a minute, so
        // the unlock is over at 22:00 of use and the 37 seconds go back.
        var bank = bank(minutes: 22.0 + 37.0 / 60)
        XCTAssertEqual(bank.balance, 1357)
        try bank.unlock(seconds: 1357, now: start, calendar: central)
        let live = try meter(bank)
        XCTAssertEqual(live.lastMark, 1320)
        XCTAssertEqual(live.alarms, marks(to: 1440))
        let verdicts = try use(&bank, minutes: 22, from: 0)
        XCTAssertEqual(verdicts[20], .counted(used: 1260, left: 97))
        XCTAssertEqual(verdicts[21], .finished(used: 1320))
        XCTAssertNil(bank.window)
        XCTAssertEqual(bank.balance, 37)
        XCTAssertEqual(bank.entries.last?.title, "Unused time")
    }

    func testALongUnlockGetsItsAlarmsAnHourAtATime() throws {
        var bank = bank(minutes: 120)
        try bank.unlock(seconds: 90 * 60, now: start, calendar: central)
        let first = try meter(bank)
        XCTAssertEqual(first.lastMark, 3600, "an hour of use at most in one set")
        XCTAssertEqual(first.alarms.count, 62)
        let verdicts = try use(&bank, minutes: 60, from: 0)
        XCTAssertEqual(verdicts[58], .counted(used: 59 * 60, left: 31 * 60))
        XCTAssertEqual(verdicts[59], .nextSet(used: 3600, left: 1800), "the last of the set, with use left: the next set is wanted")
        let second = try meter(bank)
        XCTAssertNotEqual(second.set, first.set)
        XCTAssertEqual(second.base, 3600)
        XCTAssertEqual(second.armedAt, after(3601))
        XCTAssertEqual(second.lastMark, 1800)
        XCTAssertEqual(second.early, 0, "that wasn't an early alarm")
        XCTAssertEqual(try use(&bank, minutes: 30, from: 3601).last, .finished(used: 5400))

        // 59, 60, 61 seconds and around the hour.
        func last(_ allowance: Int, base: Int = 0) -> Int {
            EarnedTime.Meter(allowance: allowance, used: base, set: 1, armedAt: start, base: base, early: 0, countedAt: start).lastMark
        }
        XCTAssertEqual(last(59), 0, "under a minute can't be counted")
        XCTAssertEqual(EarnedTime.Meter(allowance: 59, used: 0, set: 1, armedAt: start, base: 0, early: 0, countedAt: start).alarms, [])
        XCTAssertEqual(last(60), 60)
        XCTAssertEqual(last(119), 60)
        XCTAssertEqual(last(3599), 3540)
        XCTAssertEqual(last(3601), 3600)
        XCTAssertEqual(last(5400, base: 3600), 1800)
        XCTAssertEqual(last(3630, base: 3600), 0)
    }

    // MARK: The clock checks the counter (iOS 26 fires these alarms early)

    func testAnAlarmSoonerThanTheClockAllowsIsIgnored() throws {
        var bank = bank(minutes: 60)
        try bank.unlock(seconds: 15 * 60, now: start, calendar: central)
        let first = try meter(bank)
        // Two seconds after the unlock, "five minutes of use".
        XCTAssertEqual(bank.useAlarm(set: first.set, seconds: 300, now: after(2)), .early(after: 2, again: true, why: .beforeItsMark))
        let second = try meter(bank)
        XCTAssertEqual(second.used, 0, "nothing was counted")
        XCTAssertEqual(second.early, 1)
        XCTAssertNotEqual(second.set, first.set, "its set is spent, so there is a new one")
        XCTAssertEqual(second.armedAt, after(2))
        XCTAssertEqual(second.alarms, first.alarms, "for all 15 minutes still")
        XCTAssertTrue(bank.isOpen(at: after(3)), "and the apps stay open")
        // The new set counts honestly from where it was made.
        XCTAssertEqual(bank.useAlarm(set: second.set, seconds: 60, now: after(63)), .counted(used: 60, left: 840))
    }

    func testTheClockAllowsAFewSecondsEitherWay() throws {
        var bank = bank(minutes: 60)
        try bank.unlock(seconds: 15 * 60, now: start, calendar: central)
        let set = try meter(bank).set
        XCTAssertEqual(bank.useAlarm(set: set, seconds: 60, now: after(55.5)), .counted(used: 60, left: 840), "the phone's count and this clock needn't agree to the second")
        XCTAssertEqual(bank.useAlarm(set: set, seconds: 300, now: after(294)), .early(after: 294, again: true, why: .beforeItsMark), "six seconds short is too many")

        // An honest alarm that reached the extension 15 seconds late, and the next one on time: 46 seconds apart
        // by this clock, a minute apart in use.
        var late = self.bank(minutes: 60)
        try late.unlock(seconds: 15 * 60, now: start, calendar: central)
        let other = try meter(late).set
        XCTAssertEqual(late.useAlarm(set: other, seconds: 60, now: after(75)), .counted(used: 60, left: 840))
        XCTAssertEqual(late.useAlarm(set: other, seconds: 120, now: after(121)), .counted(used: 120, left: 780), "believed: an alarm can arrive a little after the use it reports")
        XCTAssertEqual(try meter(late).early, 0)
    }

    func testEveryAlarmFiringAtOnceCostsNothingAndStopsNothing() throws {
        // Forum 809410: "all my DeviceActivityMonitor.eventDidReachThreshold get activated immediately as I pick up
        // my iPhone for the first time". Here: four minutes of real use, then the whole set fires in one second.
        var bank = bank(minutes: 60)
        try bank.unlock(seconds: 15 * 60, now: start, calendar: central)
        let first = try meter(bank)
        try use(&bank, minutes: 4, from: 0)
        let burst = first.alarms.filter { $0 > 240 }.map { bank.useAlarm(set: first.set, seconds: $0, now: after(250)) }
        XCTAssertEqual(burst.first, .early(after: 250, again: true, why: .beforeItsMark))
        XCTAssertTrue(burst.dropFirst().allSatisfy { $0 == .stale }, "the rest belong to a set that's no longer live")
        let second = try meter(bank)
        XCTAssertEqual(second.used, 240, "the four honest minutes stand")
        XCTAssertEqual(second.early, 1, "one incident, one new set")
        XCTAssertEqual(second.base, 240)
        XCTAssertEqual(second.lastMark, 660, "the new set covers the 11 minutes left")
        XCTAssertEqual(try use(&bank, minutes: 11, from: 250).last, .finished(used: 900), "and the unlock still ends at 15 minutes of use")
    }

    func testABurstThatComesLateIsNotCountedEither() throws {
        // The same burst, but 20 minutes after an unlock nobody has used: by then every mark has become possible by
        // the clock since the set was made. A real count climbs a minute at a time, no faster than the clock.
        for order in ["up", "down", "middle first"] {
            var bank = bank(minutes: 60)
            try bank.unlock(seconds: 15 * 60, now: start, calendar: central)
            let first = try meter(bank)
            var alarms = first.alarms
            if order == "down" { alarms.reverse() }
            if order == "middle first" { alarms = [480] + alarms.filter { $0 != 480 } }
            let verdicts = alarms.map { bank.useAlarm(set: first.set, seconds: $0, now: after(1200), calendar: central) }
            let live = try meter(bank)
            XCTAssertNotNil(bank.window, "\(order): the unlock isn't ended by it")
            XCTAssertLessThanOrEqual(live.used, 60, "\(order): one false minute at the very most")
            XCTAssertEqual(live.early, 1, "\(order): one incident")
            XCTAssertEqual(verdicts.filter { if case .early = $0 { return true } else { return false } }.count, 1, order)
            switch order {
            case "up":
                XCTAssertEqual(verdicts[0], .counted(used: 60, left: 840), "the first could be true")
                XCTAssertEqual(verdicts[1], .early(after: 1200, again: true, why: .fasterThanTheClock), "a second minute in the same second can't")
            case "down":
                XCTAssertEqual(verdicts[0], .early(after: 1200, again: true, why: .tooFarAhead))
                XCTAssertEqual(live.used, 0)
            default:
                XCTAssertEqual(verdicts[0], .early(after: 1200, again: true, why: .tooFarAhead), "eight minutes at once")
                XCTAssertEqual(live.used, 0)
            }
            XCTAssertEqual(bank.balance, 45 * 60)
            // What wasn't used still comes back at the end.
            XCTAssertTrue(bank.settle(now: after(45 * 60), calendar: central))
            XCTAssertGreaterThanOrEqual(bank.balance, 59 * 60, order)
        }

        // Two honest minutes, then the burst half an hour in: one more minute at most, and the unlock goes on.
        var bank = bank(minutes: 60)
        try bank.unlock(seconds: 15 * 60, now: start, calendar: central)
        let set = try meter(bank).set
        try use(&bank, minutes: 2, from: 0)
        let verdicts = marks(to: 1020).filter { $0 > 120 }.map { bank.useAlarm(set: set, seconds: $0, now: after(1800), calendar: central) }
        XCTAssertEqual(verdicts[0], .counted(used: 180, left: 720))
        XCTAssertEqual(verdicts[1], .early(after: 1800, again: true, why: .fasterThanTheClock))
        XCTAssertEqual(try meter(bank).used, 180)
        XCTAssertTrue(bank.isOpen(at: after(1801)))
    }

    func testAfterTooManyEarlyAlarmsTheRestRunsByTheClock() throws {
        // Forum 814559: "the rescheduling happens almost every second and the events keep reaching the threshold
        // prematurely". The counter can't be trusted on this phone today, so the clock takes over.
        var bank = bank(minutes: 60)
        try bank.unlock(seconds: 15 * 60, now: start, calendar: central)
        try use(&bank, minutes: 3, from: 0)
        for attempt in 1...EarnedTime.Meter.mostEarly {
            let set = try meter(bank).set
            XCTAssertEqual(bank.useAlarm(set: set, seconds: 600, now: after(200 + Double(attempt))),
                           .early(after: attempt == 1 ? 201 : 1, again: true, why: .beforeItsMark))
        }
        let set = try meter(bank).set
        XCTAssertEqual(bank.useAlarm(set: set, seconds: 600, now: after(204)), .early(after: 1, again: false, why: .beforeItsMark))
        let window = try XCTUnwrap(bank.window)
        XCTAssertNil(window.meter, "no more counting")
        XCTAssertEqual(window.end, after(204 + 12 * 60), "the 12 minutes left, by the clock from now")
        XCTAssertEqual(window.paid, 12 * 60)
        XCTAssertTrue(bank.isOpen(at: after(900)))
        XCTAssertEqual(bank.useAlarm(set: set, seconds: 60, now: after(300)), .stale, "an alarm that still turns up changes nothing")
        // From here it is an ordinary clock unlock: locking early gives back the seconds left, running out gives nothing.
        var locked = bank
        XCTAssertEqual(locked.lockNow(now: after(204 + 2 * 60), calendar: central), 10 * 60)
        XCTAssertTrue(bank.settle(now: after(204 + 12 * 60), calendar: central))
        XCTAssertEqual(bank.balance, 45 * 60)
    }

    func testGoingToTheClockKeepsAPassFree() throws {
        // A partner code (15 free) with 15 banked minutes added, then the counter gives up with 20 left: of those,
        // 15 are the bank's and can still come back; the 5 left of the code can't.
        var bank = bank(minutes: 60)
        bank.partnerUnlock(seconds: 15 * 60, now: start, calendar: central)
        try bank.unlock(seconds: 15 * 60, now: after(1), calendar: central)
        try use(&bank, minutes: 10, from: 1)
        for _ in 0...EarnedTime.Meter.mostEarly {
            let set = try meter(bank).set
            bank.useAlarm(set: set, seconds: 1200, now: after(700), calendar: central)
        }
        let window = try XCTUnwrap(bank.window)
        XCTAssertNil(window.meter)
        XCTAssertEqual(window.end, after(700 + 20 * 60))
        XCTAssertEqual(window.paid, 15 * 60)
        XCTAssertEqual(bank.lockNow(now: after(700 + 60), calendar: central), 15 * 60, "19 minutes left, 15 of them paid for")
    }

    func testAnAlarmFromAnotherSetOrWithNothingOpenIsStale() throws {
        var bank = bank(minutes: 60)
        XCTAssertEqual(bank.useAlarm(set: 1, seconds: 60, now: after(61)), .stale, "nothing is unlocked")
        try bank.unlock(seconds: 15 * 60, now: start, calendar: central)
        let set = try meter(bank).set
        XCTAssertEqual(bank.useAlarm(set: set + 7, seconds: 60, now: after(61)), .stale)
        XCTAssertEqual(bank.useAlarm(set: set, seconds: 0, now: after(61)), .stale)
        XCTAssertEqual(bank.useAlarm(set: set, seconds: 60, now: after(46 * 60)), .stale, "past its latest end: over, whatever arrives")
        XCTAssertEqual(try meter(bank).used, 0)

        var clock = EarnSettings(); clock.countsUse = false
        var other = self.bank(minutes: 60, clock)
        try other.unlock(seconds: 15 * 60, now: start, calendar: central)
        XCTAssertNil(other.window?.meter, "switched back: the unlock runs by the clock, as before")
        XCTAssertEqual(other.window?.end, after(900))
        XCTAssertEqual(other.useAlarm(set: 1, seconds: 60, now: after(61)), .stale)
        XCTAssertNil(other.useLeft(at: after(61)))
    }

    func testWhateverTheCounterDoesTheUnlockEndsByTheClock() throws {
        // Three times the length, and half an hour at least.
        XCTAssertEqual(EarnedTime.Meter.ceiling(forUse: 5 * 60), 30 * 60)
        XCTAssertEqual(EarnedTime.Meter.ceiling(forUse: 10 * 60), 30 * 60)
        XCTAssertEqual(EarnedTime.Meter.ceiling(forUse: 15 * 60), 45 * 60)
        XCTAssertEqual(EarnedTime.Meter.ceiling(forUse: 60 * 60), 180 * 60)
        XCTAssertGreaterThanOrEqual(EarnedTime.Meter.ceilingFloor, 16 * 60, "Apple's shortest schedule is 15 minutes")
        var bank = bank(minutes: 60)
        try bank.unlock(seconds: 5 * 60, now: start, calendar: central)
        XCTAssertTrue(bank.isOpen(at: after(29 * 60)))
        XCTAssertFalse(bank.isOpen(at: after(30 * 60)), "no alarm ever came, and it is over all the same")
        XCTAssertEqual(bank.remaining(at: after(30 * 60)), 0)
        XCTAssertNil(bank.useLeft(at: after(30 * 60)))
    }

    func testIfNothingIsEverCountedTheDaysLaterUnlocksRunByTheClock() throws {
        // A counter that sends nothing at all would make every unlock free: open to its latest end, then all of it
        // back. Nobody has reported that, but nothing rules it out, and it looks just like unlocks nobody used.
        var bank = bank(minutes: 60)
        XCTAssertTrue(bank.countsNextUnlock)
        try bank.unlock(seconds: 5 * 60, now: start, calendar: central)
        XCTAssertTrue(bank.settle(now: after(30 * 60), calendar: central))
        XCTAssertEqual(bank.silentUnlocks, 1)
        XCTAssertEqual(bank.balance, 60 * 60, "all of it came back")
        XCTAssertNotNil(try bank.unlock(seconds: 5 * 60, now: after(31 * 60), calendar: central).meter, "once could be anything")
        XCTAssertTrue(bank.settle(now: after(61 * 60), calendar: central))
        XCTAssertEqual(bank.silentUnlocks, 2)
        XCTAssertFalse(bank.countsNextUnlock)
        let third = try bank.unlock(seconds: 5 * 60, now: after(62 * 60), calendar: central)
        XCTAssertNil(third.meter, "twice in a row: the rest of today goes by the clock")
        XCTAssertEqual(third.end, after(67 * 60))
        XCTAssertTrue(bank.settle(now: after(67 * 60), calendar: central))
        XCTAssertEqual(bank.balance, 55 * 60, "and a clock unlock that runs out gives nothing back")
        // Tomorrow it tries counting again.
        let tomorrow = at("2026-11-24T15:00:00Z")
        bank.credit([.lift(id: "b", title: "Pull", tensionSeconds: 600, ended: tomorrow.addingTimeInterval(-600))], now: tomorrow, calendar: central)
        XCTAssertNil(bank.silentUnlocks)
        XCTAssertNotNil(try bank.unlock(seconds: 5 * 60, now: tomorrow, calendar: central).meter)
    }

    func testACountedMinuteShowsTheCounterWorks() throws {
        var bank = bank(minutes: 60)
        try bank.unlock(seconds: 5 * 60, now: start, calendar: central)
        XCTAssertTrue(bank.settle(now: after(30 * 60), calendar: central))
        XCTAssertEqual(bank.silentUnlocks, 1)
        try bank.unlock(seconds: 5 * 60, now: after(31 * 60), calendar: central)
        try use(&bank, minutes: 1, from: 31 * 60)
        XCTAssertNil(bank.silentUnlocks, "one counted minute clears it")
        XCTAssertTrue(bank.settle(now: after(61 * 60), calendar: central))
        XCTAssertNil(bank.silentUnlocks, "an unlock that counted something isn't silent")
        // Locked by hand, unused: that says nothing about the counter either way.
        try bank.unlock(seconds: 5 * 60, now: after(62 * 60), calendar: central)
        bank.lockNow(now: after(62 * 60 + 5), calendar: central)
        XCTAssertNil(bank.silentUnlocks)
    }

    // MARK: Locking early

    func testLockNowCountsTheMinuteInProgress() throws {
        var bank = bank(minutes: 60)
        try bank.unlock(seconds: 30 * 60, now: start, calendar: central)
        try use(&bank, minutes: 2, from: 0)                       // counted at 0:61 and 2:01
        XCTAssertEqual(bank.lockRefund(at: after(141), calendar: central), 1800 - 120 - 20, "two counted minutes and the 20 seconds since")
        var copy = bank
        XCTAssertEqual(copy.lockNow(now: after(141), calendar: central), 1660)
        XCTAssertEqual(copy.balance, 30 * 60 + 1660)
        XCTAssertEqual(copy.entries.last?.title, "Locked early")
        XCTAssertNil(copy.window)
        // Long after the last counted minute, the minute in progress is a whole one at most.
        XCTAssertEqual(bank.lockRefund(at: after(40 * 60), calendar: central), 1800 - 120 - 60)
        XCTAssertEqual(bank.lockNow(now: after(40 * 60), calendar: central), 1620)
    }

    func testOpeningForFiftySecondsAndLockingIsNotFree() throws {
        // The Siri shortcut locks when a locked app closes. Without this, every visit under a minute would cost nothing.
        var bank = bank(minutes: 60)
        try bank.unlock(seconds: 5 * 60, now: start, calendar: central)
        XCTAssertEqual(bank.lockNow(now: after(50), calendar: central), 250)
        XCTAssertEqual(bank.balance, 60 * 60 - 50)
    }

    func testLockingOneThatAlreadyRanOutIsNotLockingEarly() throws {
        var bank = bank(minutes: 60)
        try bank.unlock(seconds: 15 * 60, now: start, calendar: central)
        try use(&bank, minutes: 5, from: 0)
        XCTAssertEqual(bank.lockRefund(at: after(46 * 60), calendar: central), 0, "nothing is open to lock")
        XCTAssertEqual(bank.lockNow(now: after(46 * 60), calendar: central), 600, "past its latest end: the 10 unused minutes, with no minute in progress")
        XCTAssertEqual(bank.entries.last?.title, "Unused time")
    }

    func testABankLimitHoldsWhatComesBackAndSaysSo() throws {
        var settings = EarnSettings(); settings.capMinutes = 60
        var bank = bank(minutes: 60, settings)
        try bank.unlock(seconds: 30 * 60, now: start, calendar: central)
        // While it's open, a walk fills the bank back up to its limit.
        bank.credit([.steps(3000, on: start, calendar: central)], now: after(60), calendar: central)
        XCTAssertEqual(bank.balance, 60 * 60)
        XCTAssertEqual(bank.lockRefund(at: after(120), calendar: central), 0, "the bank has no room")
        XCTAssertTrue(bank.settle(now: after(90 * 60), calendar: central))
        XCTAssertEqual(bank.balance, 60 * 60)
        // With some room, what fits is banked and the rest is noted on the line.
        var roomy = self.bank(minutes: 60, settings)
        try roomy.unlock(seconds: 30 * 60, now: start, calendar: central)
        roomy.credit([.steps(2000, on: start, calendar: central)], now: after(60), calendar: central)
        XCTAssertEqual(roomy.balance, 50 * 60)
        XCTAssertTrue(roomy.settle(now: after(90 * 60), calendar: central))
        XCTAssertEqual(roomy.balance, 60 * 60)
        XCTAssertEqual(roomy.entries.last?.seconds, 10 * 60)
        XCTAssertEqual(roomy.entries.last?.capped, 20 * 60)
    }

    // MARK: Adding time, passes and codes

    func testAddingTimeWhileOpenAddsUse() throws {
        var bank = bank(minutes: 60)
        try bank.unlock(seconds: 15 * 60, now: start, calendar: central)
        try use(&bank, minutes: 5, from: 0)
        let before = try meter(bank)
        let longer = try bank.unlock(seconds: 15 * 60, now: after(400), calendar: central)
        let live = try XCTUnwrap(longer.meter)
        XCTAssertEqual(longer.start, start)
        XCTAssertEqual(live.allowance, 30 * 60)
        XCTAssertEqual(live.used, 300, "what's counted stays counted")
        XCTAssertEqual(longer.paid, 25 * 60, "…and stays spent: only the 10 unused minutes of the first 15 carry on, with the new 15")
        XCTAssertNotEqual(live.set, before.set, "the alarms are made again for the longer unlock")
        XCTAssertEqual(live.base, 300)
        XCTAssertEqual(live.lastMark, 25 * 60)
        XCTAssertEqual(longer.end, after(400 + 75 * 60), "25 minutes of use left: 75 by the clock from now")
        XCTAssertEqual(bank.balance, 30 * 60)
        XCTAssertEqual(try use(&bank, minutes: 25, from: 400).last, .finished(used: 1800))
        XCTAssertEqual(bank.balance, 30 * 60)
    }

    func testAPassOrACodeIsUseTooAndIsUsedBeforeTheBank() throws {
        var bank = bank(minutes: 60)
        let code = bank.partnerUnlock(seconds: 15 * 60, now: start, calendar: central)
        XCTAssertEqual(code.meter?.allowance, 900, "a partner code is 15 minutes of use")
        XCTAssertEqual(code.paid, 0)
        try bank.unlock(seconds: 15 * 60, now: after(60), calendar: central)
        XCTAssertEqual(try meter(bank).allowance, 1800)
        XCTAssertEqual(bank.window?.paid, 900)
        // Ten minutes used: all inside the code's free 15, so the banked 15 come back whole.
        var light = bank
        try use(&light, minutes: 10, from: 60)
        XCTAssertEqual(light.lockNow(now: after(100 * 60), calendar: central), 900)
        // Twenty used: five of them were the bank's.
        try use(&bank, minutes: 20, from: 60)
        XCTAssertTrue(bank.settle(now: after(100 * 60), calendar: central))
        XCTAssertEqual(bank.balance, 45 * 60 + 600)

        var empty = self.bank(minutes: 0)
        let pass = try empty.useEmergencyPass(now: start, calendar: central)
        XCTAssertEqual(pass.meter?.allowance, 300)
        XCTAssertEqual(pass.end, after(30 * 60))
        XCTAssertTrue(empty.settle(now: after(30 * 60), calendar: central))
        XCTAssertEqual(empty.balance, 0, "a pass gives nothing back")
    }

    func testACodeTypedAfterBankedTimeWasUsedDoesNotMakeThatTimeFree() throws {
        // 15 banked minutes, 14 of them used, then a partner code for 15 more. The 14 were the bank's and stay spent.
        var bank = bank(minutes: 60)
        try bank.unlock(seconds: 15 * 60, now: start, calendar: central)
        try use(&bank, minutes: 14, from: 0)
        let window = bank.partnerUnlock(seconds: 15 * 60, now: after(15 * 60), calendar: central)
        XCTAssertEqual(window.meter?.allowance, 1800)
        XCTAssertEqual(window.paid, 60, "only the one unused banked minute can still come back")
        XCTAssertTrue(bank.settle(now: after(200 * 60), calendar: central))
        XCTAssertEqual(bank.balance, 45 * 60 + 60)

        // The same by the clock.
        var clock = EarnSettings(); clock.countsUse = false
        var other = self.bank(minutes: 60, clock)
        try other.unlock(seconds: 15 * 60, now: start, calendar: central)
        XCTAssertEqual(other.partnerUnlock(seconds: 15 * 60, now: after(14 * 60), calendar: central).paid, 60)
        XCTAssertEqual(other.lockNow(now: after(14 * 60 + 1), calendar: central), 60)
    }

    func testAfterMidnightYesterdaysUnlockGivesNothingBack() throws {
        let late = at("2026-11-24T05:50:00Z")   // Monday 11:50 pm at home
        var bank = EarnedTime(owner: .alex, now: late, calendar: central)
        bank.credit([.lift(id: "a", title: "Pull", tensionSeconds: 600, ended: late.addingTimeInterval(-600))], now: late, calendar: central)
        try bank.unlock(seconds: 30 * 60, now: late, calendar: central)
        XCTAssertTrue(bank.isOpen(at: late.addingTimeInterval(20 * 60)), "it runs on past midnight")
        var sameNight = bank
        XCTAssertEqual(sameNight.lockNow(now: late.addingTimeInterval(300), calendar: central), 29 * 60)
        var locked = bank
        XCTAssertEqual(locked.lockNow(now: late.addingTimeInterval(20 * 60), calendar: central), 0, "that was Monday's time")
        XCTAssertEqual(locked.balance, 0)

        // But time added to it after midnight is Tuesday's, and comes back if it isn't used.
        let early = late.addingTimeInterval(20 * 60)   // Tuesday 12:10 am
        bank.credit([.lift(id: "b", title: "Late pull", tensionSeconds: 600, ended: early.addingTimeInterval(-60))], now: early, calendar: central)
        XCTAssertEqual(bank.balance, 50 * 60)
        let longer = try bank.unlock(seconds: 15 * 60, now: early, calendar: central)
        XCTAssertEqual(longer.paid, 15 * 60, "Monday's 30 are spent; Tuesday's 15 are not")
        XCTAssertEqual(longer.meter?.allowance, 45 * 60)
        XCTAssertTrue(bank.settle(now: early.addingTimeInterval(4 * 3600), calendar: central))
        XCTAssertEqual(bank.balance, 50 * 60, "Tuesday's 15 minutes are back")

        var settings = EarnSettings(); settings.carryOver = true
        var kept = EarnedTime(owner: .alex, settings: settings, now: late, calendar: central)
        kept.credit([.lift(id: "a", title: "Pull", tensionSeconds: 600, ended: late.addingTimeInterval(-600))], now: late, calendar: central)
        try kept.unlock(seconds: 30 * 60, now: late, calendar: central)
        XCTAssertTrue(kept.settle(now: late.addingTimeInterval(90 * 60), calendar: central))
        XCTAssertEqual(kept.balance, 50 * 60, "with time kept overnight, it comes back")
    }

    func testAnOpenUnlockKeepsItsWayWhenTheSettingChanges() throws {
        var bank = bank(minutes: 60)
        try bank.unlock(seconds: 15 * 60, now: start, calendar: central)
        var clock = bank.settings; clock.countsUse = false
        bank.apply(clock)
        XCTAssertNotNil(bank.window?.meter)
        try bank.unlock(seconds: 5 * 60, now: after(60), calendar: central)
        XCTAssertEqual(try meter(bank).allowance, 1200, "more time for a running unlock runs the way it does")
        bank.lockNow(now: after(120), calendar: central)
        try bank.unlock(seconds: 5 * 60, now: after(180), calendar: central)
        XCTAssertNil(bank.window?.meter, "the next one goes by the setting")
    }

    // MARK: When the alarms themselves fail

    func testLostAlarmsAreMadeAgainFromTheCount() throws {
        var bank = bank(minutes: 60)
        XCTAssertNil(bank.remakeAlarms(now: start))
        try bank.unlock(seconds: 15 * 60, now: start, calendar: central)
        try use(&bank, minutes: 3, from: 0)
        let before = try meter(bank)
        let remade = try XCTUnwrap(bank.remakeAlarms(now: after(500)))
        XCTAssertNotEqual(remade.set, before.set)
        XCTAssertEqual(remade.base, 180)
        XCTAssertEqual(remade.armedAt, after(500))
        XCTAssertEqual(remade.early, 0)
        XCTAssertEqual(remade.lastMark, 720)
        XCTAssertEqual(bank.useAlarm(set: before.set, seconds: 240, now: after(501)), .stale)
        XCTAssertEqual(bank.useAlarm(set: remade.set, seconds: 60, now: after(561)), .counted(used: 240, left: 660), "the new set counts on")
    }

    func testIfTheAlarmsCannotBeSetTheUnlockRunsByTheClock() throws {
        var bank = bank(minutes: 60)
        XCTAssertNil(bank.countByClock(set: 1, now: start))
        try bank.unlock(seconds: 15 * 60, now: start, calendar: central)
        let set = try meter(bank).set
        XCTAssertNil(bank.countByClock(set: set + 1, now: after(1)), "another set's failure says nothing about this unlock")
        XCTAssertNotNil(bank.window?.meter)
        XCTAssertEqual(bank.countByClock(set: set, now: after(1)), after(901))
        XCTAssertNil(bank.window?.meter)
        XCTAssertEqual(bank.window?.paid, 900)
        XCTAssertFalse(bank.isOpen(at: after(901)))
    }

    // MARK: Saving

    func testACountingUnlockSurvivesSaving() throws {
        var bank = bank(minutes: 60)
        try bank.unlock(seconds: 15 * 60, now: start, calendar: central)
        try use(&bank, minutes: 2, from: 0)
        let back = try JSONDecoder().decode(EarnedTime.self, from: JSONEncoder().encode(bank))
        XCTAssertEqual(back, bank)
        XCTAssertEqual(back.window?.meter?.used, 120)
        XCTAssertEqual(back.alarmSets, bank.alarmSets)
    }

    func testABankSavedByBuild53StillLoadsAndCountsUseFromNowOn() throws {
        // An older build's file has no countsUse, no presetMinutes, no alarmSets, no silentUnlocks, and a window without a meter.
        var clock = EarnSettings(); clock.countsUse = false
        var old = bank(minutes: 60, clock)
        try old.unlock(seconds: 15 * 60, now: start, calendar: central)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(old)) as? [String: Any])
        var settings = try XCTUnwrap(object["settings"] as? [String: Any])
        settings["countsUse"] = nil
        settings["presetMinutes"] = nil
        object["settings"] = settings
        object["alarmSets"] = nil
        XCTAssertNil(object["silentUnlocks"])
        var window = try XCTUnwrap(object["window"] as? [String: Any])
        XCTAssertNil(window["meter"], "a clock unlock saves no meter")
        window["meter"] = nil
        object["window"] = window
        var bank = try JSONDecoder().decode(EarnedTime.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertTrue(bank.settings.countsUse, "the update brings counting by use")
        XCTAssertEqual(bank.settings.presetMinutes, [15, 30])
        XCTAssertEqual(bank.balance, 45 * 60)
        XCTAssertNil(bank.window?.meter, "the unlock that was running finishes by the clock")
        XCTAssertEqual(bank.window?.end, after(900))
        XCTAssertTrue(bank.settle(now: after(900), calendar: central))
        XCTAssertEqual(try bank.unlock(seconds: 600, now: after(1000), calendar: central).meter?.set, 1, "the next one counts use")

        // And the whole shared file, as an older build wrote it (no menuChanged).
        let state = LockState(enabled: true, ledger: old, paired: true)
        var whole = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(state)) as? [String: Any])
        whole["menuChanged"] = nil
        XCTAssertNil(try JSONDecoder().decode(LockState.self, from: JSONSerialization.data(withJSONObject: whole)).menuChanged)
    }

    // MARK: A one-minute unlock

    func testAOneMinuteUnlockIsOneMinuteOfUse() throws {
        var bank = bank(minutes: 10)
        let window = try bank.unlock(seconds: 60, now: start, calendar: central)
        XCTAssertEqual(bank.balance, 9 * 60)
        let live = try XCTUnwrap(window.meter)
        XCTAssertEqual(live.lastMark, 60)
        XCTAssertEqual(live.alarms, [60, 120, 180], "its one alarm, and two spare in case that one is lost")
        XCTAssertEqual(window.end, after(30 * 60), "by the clock it can stay open half an hour, like every short unlock")
        // Forty seconds in the apps reach no alarm: ten minutes on it is still open, with its minute to use.
        XCTAssertTrue(bank.isOpen(at: after(600)))
        XCTAssertEqual(bank.useLeft(at: after(600)), 60)
        // The minute is reached: over, and nothing comes back.
        XCTAssertEqual(bank.useAlarm(set: live.set, seconds: 60, now: after(661), calendar: central), .finished(used: 60))
        XCTAssertFalse(bank.isOpen(at: after(661)))
        XCTAssertNil(bank.window)
        XCTAssertEqual(bank.balance, 9 * 60)
    }

    func testTwoAndThreeMinuteUnlocksCountEachMinute() throws {
        for minutes in [2, 3] {
            var bank = bank(minutes: 10)
            let live = try XCTUnwrap(try bank.unlock(seconds: minutes * 60, now: start, calendar: central).meter)
            XCTAssertEqual(live.alarms, marks(to: (minutes + 2) * 60))
            let verdicts = try use(&bank, minutes: minutes, from: 0)
            XCTAssertEqual(verdicts.first, .counted(used: 60, left: (minutes - 1) * 60))
            XCTAssertEqual(verdicts.last, .finished(used: minutes * 60))
            XCTAssertEqual(bank.balance, (10 - minutes) * 60)
        }
    }

    func testAOneMinuteAlarmIsBelievedOnlyAfterAMinuteByTheClock() throws {
        var bank = bank(minutes: 10)
        var live = try XCTUnwrap(try bank.unlock(seconds: 60, now: start, calendar: central).meter)
        // iOS 26 can send an alarm the moment its set is made or a locked app is opened.
        XCTAssertEqual(bank.useAlarm(set: live.set, seconds: 60, now: after(3), calendar: central), .early(after: 3, again: true, why: .beforeItsMark))
        XCTAssertTrue(bank.isOpen(at: after(3)), "not believed: nothing is counted and it stays open")
        live = try meter(bank)
        XCTAssertEqual(live.used, 0)
        XCTAssertEqual(live.alarms, [60, 120, 180], "the set is made again, counting from nothing")
        // 54 seconds after the new set was made is still too soon. 56 is inside the few seconds of leeway.
        XCTAssertEqual(bank.useAlarm(set: live.set, seconds: 60, now: after(3 + 54), calendar: central), .early(after: 54, again: true, why: .beforeItsMark))
        live = try meter(bank)
        XCTAssertEqual(bank.useAlarm(set: live.set, seconds: 60, now: after(57 + 56), calendar: central), .finished(used: 60))
        XCTAssertEqual(bank.balance, 9 * 60)
    }

    func testAOneMinuteUnlockWhoseAlarmsKeepComingEarlyRunsItsMinuteByTheClock() throws {
        var bank = bank(minutes: 10)
        try bank.unlock(seconds: 60, now: start, calendar: central)
        var verdict = EarnedTime.UseVerdict.stale
        for second in 1...4 {
            verdict = bank.useAlarm(set: try meter(bank).set, seconds: 60, now: after(Double(second)), calendar: central)
        }
        XCTAssertEqual(verdict, .early(after: 1, again: false, why: .beforeItsMark), "three are forgiven; the fourth ends the counting")
        XCTAssertNil(bank.window?.meter)
        XCTAssertEqual(bank.window?.end, after(4 + 60), "what's left, the whole minute, runs by the clock from here")
        XCTAssertTrue(bank.isOpen(at: after(63)))
        XCTAssertFalse(bank.isOpen(at: after(64)))
        XCTAssertTrue(bank.settle(now: after(64), calendar: central))
        XCTAssertEqual(bank.balance, 9 * 60)
    }

    func testALostAlarmEndsAOneMinuteUnlockAtItsSpare() throws {
        var bank = bank(minutes: 10)
        let live = try XCTUnwrap(try bank.unlock(seconds: 60, now: start, calendar: central).meter)
        // The one-minute alarm never arrives. The spare at two minutes of use does.
        XCTAssertEqual(bank.useAlarm(set: live.set, seconds: 120, now: after(125), calendar: central), .finished(used: 60))
        XCTAssertFalse(bank.isOpen(at: after(125)))
        XCTAssertEqual(bank.balance, 9 * 60, "a minute was paid for and a minute is counted")
    }

    func testAOneMinuteUnlockByTheClockIsSixtySeconds() throws {
        var byClock = EarnSettings()
        byClock.countsUse = false
        var bank = bank(minutes: 10, byClock)
        let window = try bank.unlock(seconds: 60, now: start, calendar: central)
        XCTAssertNil(window.meter)
        XCTAssertEqual(window.end, after(60))
        XCTAssertTrue(bank.isOpen(at: after(59)))
        XCTAssertFalse(bank.isOpen(at: after(60)))
        // Its wake-up is the warning of a 15-minute schedule (Apple's shortest), which the monitor allows to come
        // up to 90 seconds early: any wake-up in the minute would end it.
        var early = bank
        XCTAssertTrue(early.settle(now: after(5), slack: 90, calendar: central))
        XCTAssertFalse(bank.settle(now: after(59), calendar: central))
        XCTAssertTrue(bank.settle(now: after(60), calendar: central))
        XCTAssertEqual(bank.balance, 9 * 60)
    }

    func testLockingAOneMinuteUnlockEarlyGivesBackTheRestOfTheMinute() throws {
        var bank = bank(minutes: 10)
        try bank.unlock(seconds: 60, now: start, calendar: central)
        XCTAssertEqual(bank.lockRefund(at: after(20), calendar: central), 40)
        var late = bank
        XCTAssertEqual(bank.lockNow(now: after(20), calendar: central), 40, "20 seconds by the clock count as used")
        XCTAssertEqual(bank.balance, 9 * 60 + 40)
        XCTAssertEqual(late.lockNow(now: after(90), calendar: central), 0, "after a minute by the clock there is nothing to give back")
    }

    func testOneMinuteUnlocksThatAreNeverUsedUpPutTheDayOnTheClock() throws {
        // Under a minute in the apps reaches no alarm, so a one-minute unlock that isn't used up looks exactly like
        // a counter that sends nothing: it comes back whole, and the second in a row ends counting for the day.
        var bank = bank(minutes: 10)
        try bank.unlock(seconds: 60, now: start, calendar: central)
        XCTAssertTrue(bank.settle(now: after(30 * 60), calendar: central))
        XCTAssertEqual(bank.balance, 10 * 60, "nothing was counted, so the minute comes back")
        XCTAssertTrue(bank.countsNextUnlock)
        try bank.unlock(seconds: 60, now: after(31 * 60), calendar: central)
        XCTAssertTrue(bank.settle(now: after(61 * 60), calendar: central))
        XCTAssertFalse(bank.countsNextUnlock)
        let third = try bank.unlock(seconds: 60, now: after(62 * 60), calendar: central)
        XCTAssertNil(third.meter)
        XCTAssertEqual(third.end, after(63 * 60), "one minute by the clock")
    }

    // MARK: What an unlock came to

    /// Runs `change` on the bank and returns the receipt for the unlock it ended, as the app and the monitor do.
    private func closing(_ bank: inout EarnedTime, at now: Date, _ change: (inout EarnedTime) -> Void) -> EarnedTime.Receipt? {
        let before = bank
        change(&bank)
        return bank.receipt(since: before, now: now, calendar: central)
    }

    func testTheShortcutsReceiptIsTheUseThatWasCountedNotTheLengthPicked() throws {
        // 15 minutes picked out of 30. Seven are counted, and the shortcut locks 9 seconds into the eighth.
        var bank = bank(minutes: 30)
        try bank.unlock(seconds: 15 * 60, now: start, calendar: central)
        try use(&bank, minutes: 7, from: 0)
        let receipt = try XCTUnwrap(closing(&bank, at: after(430)) { $0.lockNow(now: self.after(430), calendar: self.central) })
        XCTAssertEqual(receipt, EarnedTime.Receipt(used: 429, free: false, left: 15 * 60 + 471, carries: false))
        XCTAssertEqual(LockedNotice.body(receipt), "Used 8 min. 22 min left today.", "7:09 used reads 8, 22:51 left reads 22: together, the 30 there were")
        XCTAssertEqual(LockedNotice.title, "Apps locked")
    }

    func testAnUnlockWhoseUseIsCountedUpLeavesAReceipt() throws {
        var bank = bank(minutes: 30)
        try bank.unlock(seconds: 15 * 60, now: start, calendar: central)
        try use(&bank, minutes: 14, from: 0)
        let set = try meter(bank).set
        var verdict = EarnedTime.UseVerdict.stale
        let receipt = try XCTUnwrap(closing(&bank, at: after(901)) { verdict = $0.useAlarm(set: set, seconds: 900, now: self.after(901), calendar: self.central) })
        XCTAssertEqual(verdict, .finished(used: 900))
        XCTAssertEqual(receipt, EarnedTime.Receipt(used: 900, free: false, left: 900, carries: false))
        XCTAssertEqual(LockedNotice.body(receipt), "Used 15 min. 15 min left today.")
        // An alarm that only counts ends nothing, so it leaves none.
        var other = self.bank(minutes: 30)
        try other.unlock(seconds: 15 * 60, now: start, calendar: central)
        let live = try meter(other).set
        XCTAssertNil(closing(&other, at: after(61)) { $0.useAlarm(set: live, seconds: 60, now: self.after(61), calendar: self.central) })
    }

    func testAnUnlockThatRunsToItsLatestEndBillsOnlyWhatWasCounted() throws {
        var bank = bank(minutes: 30)
        try bank.unlock(seconds: 15 * 60, now: start, calendar: central)
        try use(&bank, minutes: 7, from: 0)
        XCTAssertNil(closing(&bank, at: after(20 * 60)) { $0.settle(now: self.after(20 * 60), calendar: self.central) }, "still open: nothing ended")
        let receipt = try XCTUnwrap(closing(&bank, at: after(45 * 60)) { $0.settle(now: self.after(45 * 60), calendar: self.central) })
        XCTAssertEqual(LockedNotice.body(receipt), "Used 7 min. 23 min left today.")
        XCTAssertNil(closing(&bank, at: after(46 * 60)) { $0.settle(now: self.after(46 * 60), calendar: self.central) }, "one receipt for one unlock")
        XCTAssertNil(closing(&bank, at: after(46 * 60)) { $0.lockNow(now: self.after(46 * 60), calendar: self.central) })
    }

    func testByTheClockTheReceiptIsTheTimeItWasOpen() throws {
        var byClock = EarnSettings()
        byClock.countsUse = false
        var bank = bank(minutes: 30, byClock)
        try bank.unlock(seconds: 15 * 60, now: start, calendar: central)
        var early = bank
        let stopped = try XCTUnwrap(closing(&early, at: after(440)) { $0.lockNow(now: self.after(440), calendar: self.central) })
        XCTAssertEqual(stopped.used, 440)
        XCTAssertEqual(LockedNotice.body(stopped), "Used 8 min. 22 min left today.")
        let ran = try XCTUnwrap(closing(&bank, at: after(900)) { $0.settle(now: self.after(900), calendar: self.central) })
        XCTAssertEqual(LockedNotice.body(ran), "Used 15 min. 15 min left today.")
    }

    func testTimeAddedWhileOpenIsOnTheSameReceipt() throws {
        var bank = bank(minutes: 30)
        try bank.unlock(seconds: 5 * 60, now: start, calendar: central)
        try use(&bank, minutes: 3, from: 0)
        try bank.unlock(seconds: 5 * 60, now: after(200), calendar: central)
        try use(&bank, minutes: 3, from: 200)
        // Adding time moved its latest end out to half an hour after the adding.
        XCTAssertNil(closing(&bank, at: after(30 * 60)) { $0.settle(now: self.after(30 * 60), calendar: self.central) })
        let receipt = try XCTUnwrap(closing(&bank, at: after(40 * 60)) { $0.settle(now: self.after(40 * 60), calendar: self.central) })
        XCTAssertEqual(receipt.used, 6 * 60, "ten minutes taken in two goes, six counted")
        XCTAssertEqual(LockedNotice.body(receipt), "Used 6 min. 24 min left today.")
    }

    func testCountingGivenUpPartWayStillBillsBothParts() throws {
        // Three minutes are counted, then the alarms come early once too often and the last 12 run by the clock.
        // Locked 5 minutes after that: 3 counted + 5 by the clock.
        var bank = bank(minutes: 30)
        try bank.unlock(seconds: 15 * 60, now: start, calendar: central)
        try use(&bank, minutes: 3, from: 0)
        for attempt in 1...(EarnedTime.Meter.mostEarly + 1) {
            bank.useAlarm(set: try meter(bank).set, seconds: 600, now: after(200 + Double(attempt)), calendar: central)
        }
        XCTAssertNil(bank.window?.meter)
        let receipt = try XCTUnwrap(closing(&bank, at: after(204 + 300)) { $0.lockNow(now: self.after(204 + 300), calendar: self.central) })
        XCTAssertEqual(receipt.used, 8 * 60)
        XCTAssertEqual(LockedNotice.body(receipt), "Used 8 min. 22 min left today.")
    }

    func testAPassOrACodeIsNotBilled() throws {
        var empty = bank(minutes: 0)
        try empty.useEmergencyPass(now: start, calendar: central)
        let pass = try XCTUnwrap(closing(&empty, at: after(30 * 60)) { $0.settle(now: self.after(30 * 60), calendar: self.central) })
        XCTAssertEqual(pass, EarnedTime.Receipt(used: 0, free: true, left: 0, carries: false))
        XCTAssertEqual(LockedNotice.body(pass), "That time wasn’t from your bank. Nothing left today.")

        // A code, then 15 banked minutes on top. Ten minutes used: all inside the code's free 15.
        var bank = bank(minutes: 60)
        bank.partnerUnlock(seconds: 15 * 60, now: start, calendar: central)
        try bank.unlock(seconds: 15 * 60, now: after(60), calendar: central)
        var light = bank
        try use(&light, minutes: 10, from: 60)
        let free = try XCTUnwrap(closing(&light, at: after(100 * 60)) { $0.settle(now: self.after(100 * 60), calendar: self.central) })
        XCTAssertEqual(LockedNotice.body(free), "That time wasn’t from your bank. 1 h left today.")
        // Twenty used: five of them were the bank's.
        try use(&bank, minutes: 20, from: 60)
        let partly = try XCTUnwrap(closing(&bank, at: after(100 * 60)) { $0.settle(now: self.after(100 * 60), calendar: self.central) })
        XCTAssertEqual(partly.used, 300)
        XCTAssertEqual(LockedNotice.body(partly), "Used 5 min. 55 min left today.")
    }

    func testAOneMinuteUnlockThatIsNeverUsedUpSaysItCameBack() throws {
        var bank = bank(minutes: 10)
        try bank.unlock(seconds: 60, now: start, calendar: central)
        let receipt = try XCTUnwrap(closing(&bank, at: after(30 * 60)) { $0.settle(now: self.after(30 * 60), calendar: self.central) })
        XCTAssertEqual(receipt.used, 0)
        XCTAssertEqual(LockedNotice.body(receipt), "Under a minute used, so it all came back. 10 min left today.")
    }

    func testWhatIsLeftIsTodaysUnlessTimeIsKept() throws {
        var kept = EarnSettings()
        kept.carryOver = true
        var bank = bank(minutes: 30, kept)
        try bank.unlock(seconds: 15 * 60, now: start, calendar: central)
        try use(&bank, minutes: 15, from: 0)
        XCTAssertNil(bank.window, "its last alarm ended it")
        XCTAssertEqual(LockedNotice.body(EarnedTime.Receipt(used: 900, free: false, left: bank.balance, carries: true)), "Used 15 min. 15 min left.")
        XCTAssertEqual(LockedNotice.body(EarnedTime.Receipt(used: 900, free: false, left: 59, carries: false)), "Used 15 min. Nothing left today.")
        XCTAssertEqual(LockedNotice.body(EarnedTime.Receipt(used: 60, free: false, left: 3 * 3600 + 300, carries: false)), "Used 1 min. 3 h 5 min left today.")

        // Monday 11:50 pm, 30 banked, 15 opened. Locked at 12:10 am: Monday's bank is gone, and so is what it opened.
        let late = at("2026-11-24T05:50:00Z")
        var night = EarnedTime(owner: .alex, now: late, calendar: central)
        night.credit([.lift(id: "a", title: "Pull", tensionSeconds: 360, ended: late.addingTimeInterval(-600))], now: late, calendar: central)
        try night.unlock(seconds: 15 * 60, now: late, calendar: central)
        let after = late.addingTimeInterval(20 * 60)
        let receipt = try XCTUnwrap(closing(&night, at: after) { $0.lockNow(now: after, calendar: self.central) })
        XCTAssertEqual(receipt, EarnedTime.Receipt(used: 900, free: false, left: 0, carries: false))
        XCTAssertEqual(LockedNotice.body(receipt), "Used 15 min. Nothing left today.")
    }

    func testEachNoticeHasItsOwnIdUnderOnePrefix() {
        XCTAssertTrue(LockedNotice.id(at: start).hasPrefix(LockedNotice.idPrefix))
        XCTAssertNotEqual(LockedNotice.id(at: start), LockedNotice.id(at: after(1)))
        XCTAssertFalse(LockedNotice.id(at: start).hasPrefix(UnlockChoices.noticeID), "never taken for the \"How long?\" notification")
    }

    // MARK: The lengths "Use Now" offers

    func testTheLengthsAreKeptTidy() {
        XCTAssertEqual(EarnSettings().presetMinutes, [15, 30])
        XCTAssertEqual(EarnSettings.presets([30, 15]), [15, 30], "shortest first")
        XCTAssertEqual(EarnSettings.presets([12, 13, 44]), [10, 15, 45], "from 5 minutes up, whole steps of 5 minutes")
        XCTAssertEqual(EarnSettings.presets([3, 1, 2]), [1, 2, 3], "under 5 minutes, any whole minute (Alex: \"Allow these to go to like 1,2,3 min too\")")
        XCTAssertEqual(EarnSettings.presets([4, 6, 8]), [4, 5, 10])
        XCTAssertEqual(EarnSettings.presetLadder.prefix(8), [1, 2, 3, 4, 5, 10, 15, 20])
        XCTAssertEqual(EarnSettings.presetLadder.last, 240)
        XCTAssertEqual(EarnSettings.presetLadder, EarnSettings.presetLadder.sorted())
        XCTAssertTrue(EarnSettings.presetLadder.allSatisfy { EarnSettings.presets([$0]) == [$0] }, "every length of the ladder is kept as it is")
        XCTAssertEqual(EarnSettings.presets([20, 20, 21]), [20], "no repeats")
        XCTAssertEqual(EarnSettings.presets([5, 10, 15, 20]), [5, 10, 15], "three at most")
        XCTAssertEqual(EarnSettings.presets([0, -30, 900]), [240], "under a minute isn't a length, and 4 hours is the longest")
        XCTAssertEqual(EarnSettings.presets([0, -30]), [15, 30])
        XCTAssertEqual(EarnSettings.presets([]), [15, 30], "never none")
        var settings = EarnSettings()
        settings.presetMinutes = [61, 7, 7]
        XCTAssertEqual(settings.clamped().presetMinutes, [5, 60])
    }

    func testSteppingAddingAndRemovingALength() {
        var settings = EarnSettings()
        XCTAssertEqual(settings.presetsStepping(0, up: true), [20, 30])
        XCTAssertEqual(settings.presetsStepping(1, up: false), [15, 25])
        settings.presetMinutes = [25, 30]
        XCTAssertEqual(settings.presetsStepping(0, up: true), [25, 30], "a length stops short of its neighbour")
        XCTAssertEqual(settings.presetsStepping(1, up: false), [25, 30])
        settings.presetMinutes = [5, 240]
        XCTAssertEqual(settings.presetsStepping(0, up: false), [4, 240], "under 5 minutes a step is a minute")
        XCTAssertEqual(settings.presetsStepping(0, up: true), [10, 240], "and from 5 minutes up it is 5")
        settings.presetMinutes = [1, 240]
        XCTAssertEqual(settings.presetsStepping(0, up: false), [1, 240], "1 minute is the shortest")
        XCTAssertEqual(settings.presetsStepping(1, up: true), [1, 240], "4 hours the longest")
        XCTAssertEqual(settings.presetsStepping(2, up: true), [1, 240], "no such length")
        XCTAssertEqual(settings.presetsAdding(), [1, 240], "nothing longer to add")

        // The whole way down from 15 and back up: 10, 5, 4, 3, 2, 1, and 1 again.
        settings.presetMinutes = [15]
        var down: [Int] = []
        for _ in 0..<7 { settings.presetMinutes = settings.presetsStepping(0, up: false); down += settings.presetMinutes }
        XCTAssertEqual(down, [10, 5, 4, 3, 2, 1, 1])
        var up: [Int] = []
        for _ in 0..<6 { settings.presetMinutes = settings.presetsStepping(0, up: true); up += settings.presetMinutes }
        XCTAssertEqual(up, [2, 3, 4, 5, 10, 15])
        settings.presetMinutes = [1, 2, 3]
        for index in 0..<3 {
            XCTAssertEqual(settings.presetsStepping(index, up: false), [1, 2, 3], "short lengths stop at each other too")
        }
        XCTAssertEqual(settings.presetsStepping(0, up: true), [1, 2, 3])
        XCTAssertEqual(settings.presetsStepping(1, up: true), [1, 2, 3])
        XCTAssertEqual(settings.presetsStepping(2, up: true), [1, 2, 4])
        settings.presetMinutes = [4, 10]
        XCTAssertEqual(settings.presetsStepping(0, up: true), [5, 10])
        XCTAssertEqual(settings.presetsStepping(1, up: false), [4, 5])

        settings.presetMinutes = [15, 30]
        XCTAssertEqual(settings.presetsAdding(), [15, 30, 60])
        settings.presetMinutes = [15, 30, 60]
        XCTAssertEqual(settings.presetsAdding(), [15, 30, 60], "three is all the lock screen's menu holds")
        XCTAssertEqual(settings.presetsDroppingLast(), [15, 30])
        settings.presetMinutes = [20]
        XCTAssertEqual(settings.presetsDroppingLast(), [20], "always at least one")
        XCTAssertEqual(settings.presetsAdding(), [20, 40])
        settings.presetMinutes = [1]
        XCTAssertEqual(settings.presetsAdding(), [1, 2], "twice the longest")
        settings.presetMinutes = [1, 2]
        XCTAssertEqual(settings.presetsAdding(), [1, 2, 4])
        settings.presetMinutes = [3]
        XCTAssertEqual(settings.presetsAdding(), [3, 5], "6 isn't a length: the nearest that is")
        settings.presetMinutes = [4]
        XCTAssertEqual(settings.presetsAdding(), [4, 10])
    }

    func testTheLengthsSurviveSavingAndComeBackTidy() throws {
        var settings = EarnSettings()
        settings.presetMinutes = [10, 45, 90]
        settings.countsUse = false
        let back = try JSONDecoder().decode(EarnSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(back, settings)
        let damaged = try JSONDecoder().decode(EarnSettings.self, from: Data(#"{"carryOver":false,"presetMinutes":[90,90,3,0,17]}"#.utf8))
        XCTAssertEqual(damaged.presetMinutes, [3, 15, 90])
        settings.presetMinutes = [1, 2, 3]
        XCTAssertEqual(try JSONDecoder().decode(EarnSettings.self, from: JSONEncoder().encode(settings)).presetMinutes, [1, 2, 3])
    }

    func testAMenuDrawnBeforeTheLengthsChangedIsNotActedOn() throws {
        // The lock screen was drawn with 15 and 30: "15 minutes / 30 minutes / Other Amount…". A third length is
        // added in Pelotonal, and then line 3 of that old menu is pressed. By position it now means 60 minutes.
        var state = LockState(enabled: true, ledger: bank(minutes: 120))
        XCTAssertEqual(LockScreen.resolve(menuItem: 2, state.ledger, now: start, calendar: central), .ask)
        XCTAssertTrue(state.takeMenuPress(), "nothing has changed: a press counts")
        var longer = state.ledger.settings
        longer.presetMinutes = [15, 30, 60]
        state.apply(longer)
        XCTAssertEqual(state.menuChanged, true)
        XCTAssertEqual(LockScreen.resolve(menuItem: 2, state.ledger, now: start, calendar: central), .unlock(seconds: 3600), "what the old third line would now do")
        XCTAssertFalse(state.takeMenuPress(), "so the first press after the change only draws the lock screen again")
        XCTAssertNil(state.menuChanged)
        XCTAssertTrue(state.takeMenuPress(), "and the next, on the menu as it now is, counts")
        // A change to anything else leaves the menu's meaning alone.
        var rates = state.ledger.settings
        rates.perBikeMile = 0.5
        state.apply(rates)
        XCTAssertNil(state.menuChanged)
        XCTAssertEqual(state.ledger.settings.perBikeMile, 0.5)
    }

    // MARK: What needs the partner's code

    func testCountingUseNeedsTheCodeAndTheLengthsNeverDo() {
        var clock = EarnSettings(); clock.countsUse = false
        var counting = clock; counting.countsUse = true
        func policy(_ settings: EarnSettings) -> LockPolicy { LockPolicy(enabled: true, owner: .alex, settings: settings) }
        XCTAssertEqual(LockPolicy.weakenings(from: policy(clock), to: policy(counting)), [.countsUse], "the same minutes last longer: that loosens the lock")
        XCTAssertEqual(LockPolicy.Weakening.countsUse.text, "Counts only the time spent in locked apps, not the clock")
        XCTAssertTrue(LockPolicy.needsPartnerCode(from: policy(clock), to: policy(counting), paired: true))
        XCTAssertEqual(LockPolicy.weakenings(from: policy(counting), to: policy(clock)), [], "back to the clock is stricter, and free")

        var lengths = counting; lengths.presetMinutes = [60, 120, 240]
        XCTAssertEqual(LockPolicy.weakenings(from: policy(counting), to: policy(lengths)), [], "they change what's offered, not what's earned")
        XCTAssertFalse(LockPolicy.needsPartnerCode(from: policy(counting), to: policy(lengths), paired: true))
    }
}
