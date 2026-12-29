import XCTest
@testable import RideCore
#if canImport(CoreGraphics) && canImport(ImageIO)
import CoreGraphics
import ImageIO
#endif

/// The lock screen's picture: what the gauge shows for a bank (`LockDial`), and that it draws (`LockDialPicture`).
final class LockDialTests: HomeTestCase {
    private let central: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Winnipeg")!
        return calendar
    }()
    private func at(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
    /// A Monday, 4 pm.
    private var now: Date { at("2026-11-23T22:00:00Z") }
    private var tomorrow: Date { at("2026-11-24T15:00:00Z") }
    private func ledger(_ owner: Rider = .alex, carryOver: Bool = false) -> EarnedTime {
        var settings = EarnSettings()
        settings.carryOver = carryOver
        settings.countsUse = false   // unlocks by the clock here: the gauge only cares what the bank holds
        return EarnedTime(owner: owner, settings: settings, now: now, calendar: central)
    }
    private func lift(minutes: Double) -> EarnedTime.Earning {
        .lift(id: "a", title: "Pull Progression", tensionSeconds: minutes * 60, ended: now.addingTimeInterval(-3600))
    }
    private func ride(miles: Double) -> EarnedTime.Earning {
        .ride(HouseholdRide(id: "r", rider: .alex, completedAt: now.addingTimeInterval(-1800), durationMs: 1_800_000, measuredMs: 1_800_000,
                            workJoules: 300_000, distanceMeters: miles * Distance.metersPerMile))!
    }
    private func steps(_ count: Double) -> EarnedTime.Earning { .steps(count, on: now, calendar: central) }
    /// Alex's rates: 5 minutes under tension earn 25, 9 miles earn 9, 8,000 steps earn 80.
    private var full: EarnedTime {
        var bank = ledger()
        bank.credit([lift(minutes: 5), ride(miles: 9), steps(8000)], now: now, calendar: central)
        return bank
    }

    // MARK: What the gauge shows

    func testTheGaugeIsTodaysEarningsInTheAppsOrder() {
        let dial = LockDial.make(full, now: now, calendar: central)
        XCTAssertEqual(dial.banked, 114 * 60)
        XCTAssertEqual(dial.owner, .alex)
        XCTAssertEqual(dial.parts.map(\.source), [.lift, .ride, .steps], "Tonal, Peloton, steps: the order the app lists them")
        XCTAssertEqual(dial.parts.map(\.seconds), [25 * 60, 9 * 60, 80 * 60])
        XCTAssertEqual(dial.parts.reduce(0) { $0 + $1.share }, 1, accuracy: 1e-9, "nothing spent: the gauge is full")
        XCTAssertEqual(dial.parts[0].share, 25.0 / 114, accuracy: 1e-9)
        XCTAssertTrue(dial.hasBank)

        // One lift and nothing else: all amber.
        var bank = ledger()
        bank.credit([lift(minutes: 5)], now: now, calendar: central)
        XCTAssertEqual(LockDial.make(bank, now: now, calendar: central).parts, [LockDial.Part(source: .lift, seconds: 1500, share: 1)])
    }

    func testSpendingDrainsTheGauge() throws {
        var bank = full
        try bank.unlock(seconds: 57 * 60, now: now, calendar: central)
        var dial = LockDial.make(bank, now: now, calendar: central)
        XCTAssertEqual(dial.banked, 57 * 60)
        XCTAssertEqual(dial.parts.reduce(0) { $0 + $1.share }, 0.5, accuracy: 1e-9, "half of today's time is left, so half the gauge is lit")
        XCTAssertEqual(dial.parts.map(\.seconds), [25 * 60, 9 * 60, 80 * 60], "what today earned doesn't change")
        XCTAssertEqual(dial.parts[2].share / dial.parts[0].share, 80.0 / 25, accuracy: 1e-9, "the colours keep their proportions")

        // "Lock Now" gives time back, and the gauge fills again by that much.
        bank.lockNow(now: now.addingTimeInterval(600), calendar: central)
        dial = LockDial.make(bank, now: now.addingTimeInterval(600), calendar: central)
        XCTAssertEqual(dial.banked, 104 * 60)
        XCTAssertEqual(dial.parts.reduce(0) { $0 + $1.share }, 104.0 / 114, accuracy: 1e-9)
    }

    func testNothingBankedIsADarkGauge() throws {
        var dial = LockDial.make(ledger(), now: now, calendar: central)
        XCTAssertEqual(dial.banked, 0)
        XCTAssertEqual(dial.parts, [])
        XCTAssertFalse(dial.hasBank)
        XCTAssertTrue(dial.stretches.isEmpty)

        // Under a minute is nothing, as everywhere else.
        var bank = ledger()
        bank.credit([steps(50)], now: now, calendar: central)   // 30 seconds
        dial = LockDial.make(bank, now: now, calendar: central)
        XCTAssertEqual(dial.parts, [])
        XCTAssertEqual(dial.figure.map(\.text), ["0", "min"])

        // The next morning the lock screen can't save, but its picture still knows yesterday's time is gone.
        dial = LockDial.make(full, now: tomorrow, calendar: central)
        XCTAssertEqual(dial.banked, 0)
        XCTAssertEqual(dial.parts, [])

        // All spent: dark again, whatever today earned.
        bank = full
        try bank.unlock(seconds: bank.balance, now: now, calendar: central)
        XCTAssertEqual(LockDial.make(bank, now: now, calendar: central).parts, [])

        XCTAssertNil(LockDial.unreadable.banked)
        XCTAssertEqual(LockDial.unreadable.figure, [], "no number when the bank can't be read")
    }

    func testTimeCarriedOverIsItsOwnStretch() {
        // With "keep unused time overnight" on, yesterday's 25 minutes are still there, with no workout of today's
        // behind them. A walk today sits before them on the gauge.
        var bank = ledger(carryOver: true)
        bank.credit([lift(minutes: 5)], now: now, calendar: central)
        var dial = LockDial.make(bank, now: tomorrow, calendar: central)
        XCTAssertEqual(dial.parts, [LockDial.Part(source: .earlier, seconds: 1500, share: 1)])

        bank.credit([.steps(1500, on: tomorrow, calendar: central)], now: tomorrow, calendar: central)   // 15 minutes
        dial = LockDial.make(bank, now: tomorrow, calendar: central)
        XCTAssertEqual(dial.banked, 40 * 60)
        XCTAssertEqual(dial.parts.map(\.source), [.steps, .earlier])
        XCTAssertEqual(dial.parts.map(\.share), [15.0 / 40, 25.0 / 40])
    }

    func testADamagedBankStillMakesALockScreen() throws {
        // A crash in the lock-screen extension leaves Apple's plain screen, so numbers no bank could really hold
        // must not trap: here every earning and the balance are as large as an integer goes.
        var saved = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(full)) as? [String: Any])
        var entries = try XCTUnwrap(saved["entries"] as? [[String: Any]])
        XCTAssertEqual(entries.count, 3)
        for index in entries.indices { entries[index]["seconds"] = Int.max }
        saved["entries"] = entries
        for balance in [Int.max, 600] {
            saved["balance"] = balance
            let bank = try JSONDecoder().decode(EarnedTime.self, from: JSONSerialization.data(withJSONObject: saved))
            let screen = LockScreen.make(bank, now: now, calendar: central)
            XCTAssertEqual(screen.secondary, "Use Now")
            XCTAssertEqual(screen.dial.parts.count, 3)
            XCTAssertTrue(screen.dial.parts.allSatisfy { $0.share.isFinite && $0.share >= 0 && $0.share <= 1 })
            XCTAssertLessThanOrEqual(screen.dial.stretches.last?.to ?? 2, 1)
            #if canImport(CoreGraphics) && canImport(ImageIO)
            XCTAssertNotNil(LockDialPicture.render(screen.dial, fontFolders: [fonts]))
            #endif
        }
    }

    func testTheFigureIsBigNumbersWithSmallUnits() {
        func figure(_ seconds: Int?) -> String {
            LockDial(banked: seconds, parts: [], owner: .alex).figure.map(\.text).joined(separator: " ")
        }
        XCTAssertEqual(figure(25 * 60), "25 min")
        XCTAssertEqual(figure(25 * 60 + 59), "25 min", "whole minutes, like the title")
        XCTAssertEqual(figure(59 * 60), "59 min")
        XCTAssertEqual(figure(60 * 60), "1 h")
        XCTAssertEqual(figure(105 * 60), "1 h 45 m")
        XCTAssertEqual(figure(125 * 60), "2 h 5 m")
        XCTAssertEqual(figure(600 * 60), "10 h")
        XCTAssertEqual(figure(0), "0 min")
        XCTAssertEqual(figure(-30), "0 min")
        XCTAssertEqual(figure(nil), "")
    }

    func testStretchesFollowEachOtherAndAShortOneStillShows() {
        var dial = LockDial.make(full, now: now, calendar: central)
        var stretches = dial.stretches
        XCTAssertEqual(stretches.map(\.source), [.lift, .ride, .steps])
        XCTAssertEqual(stretches.first?.from, 0)
        XCTAssertEqual(stretches.last?.to ?? 0, 1, accuracy: 1e-9)
        XCTAssertEqual(stretches[0].to, stretches[1].from, accuracy: 1e-9)
        XCTAssertEqual(stretches[1].to, stretches[2].from, accuracy: 1e-9)

        // A two-minute walk beside a 100-minute lift would be a hair: it gets enough length to be seen, and the
        // gauge is no fuller for it.
        dial = LockDial(banked: 102 * 60, parts: [.init(source: .lift, seconds: 6000, share: 100.0 / 102), .init(source: .steps, seconds: 120, share: 2.0 / 102)], owner: .alex)
        stretches = dial.stretches
        XCTAssertEqual(stretches[1].to - stretches[1].from, 0.035, accuracy: 1e-9)
        XCTAssertEqual(stretches[1].to, 1, accuracy: 1e-9)

        // Nearly all spent: still a dot of colour, never more than the gauge.
        dial = LockDial(banked: 60, parts: [.init(source: .lift, seconds: 6000, share: 0.01)], owner: .alex)
        XCTAssertEqual(dial.stretches.last?.to ?? 0, 0.035, accuracy: 1e-9)
        // Numbers that make no sense draw nothing rather than something wrong.
        dial = LockDial(banked: 600, parts: [.init(source: .lift, seconds: 600, share: .nan), .init(source: .ride, seconds: 0, share: -1)], owner: .alex)
        XCTAssertTrue(dial.stretches.isEmpty)
        dial = LockDial(banked: 600, parts: [.init(source: .lift, seconds: 600, share: 4), .init(source: .steps, seconds: 600, share: 4)], owner: .alex)
        XCTAssertEqual(dial.stretches.last?.to ?? 0, 1, accuracy: 1e-9)
    }

    // MARK: The dial in one colour

    func testTheDialsShareOfOneColour() throws {
        // Nothing spent of today's 114 minutes: full. Half spent and closed again: the half that's left.
        var bank = full
        XCTAssertEqual(bank.dialShare(at: now, calendar: central), 1, accuracy: 1e-9)
        XCTAssertEqual(ledger().dialShare(at: now, calendar: central), 0)
        try bank.unlock(seconds: 57 * 60, now: now, calendar: central)
        // Open, by the clock: what is left of the 57 minutes, not of the bank.
        XCTAssertEqual(bank.dialShare(at: now, calendar: central), 1, accuracy: 0.001)
        XCTAssertEqual(bank.dialShare(at: now.addingTimeInterval(57 * 30), calendar: central), 0.5, accuracy: 0.001)
        let over = now.addingTimeInterval(57 * 60 + 1)
        XCTAssertEqual(bank.dialShare(at: over, calendar: central), 0.5, accuracy: 0.001, "run out: the bank again")
        // Gone at midnight; carried over, more is there than today earned, and the dial is full.
        XCTAssertEqual(full.dialShare(at: tomorrow, calendar: central), 0)
        var kept = ledger(carryOver: true)
        kept.credit([lift(minutes: 5)], now: now, calendar: central)
        XCTAssertEqual(kept.dialShare(at: tomorrow, calendar: central), 1)

        // With a limit of an hour, 25 minutes light 25 sixtieths of it.
        var settings = EarnSettings()
        settings.capMinutes = 60
        var capped = EarnedTime(owner: .alex, settings: settings, now: now, calendar: central)
        capped.credit([lift(minutes: 5)], now: now, calendar: central)
        XCTAssertEqual(capped.dialShare(at: now, calendar: central), 25.0 / 60, accuracy: 1e-9)

        // Counting use: the minutes that are left to use, however late it is.
        settings = EarnSettings()
        settings.countsUse = true
        var counting = EarnedTime(owner: .alex, settings: settings, now: now, calendar: central)
        counting.credit([lift(minutes: 5)], now: now, calendar: central)
        let set = try XCTUnwrap(try counting.unlock(seconds: 20 * 60, now: now, calendar: central).meter?.set)
        XCTAssertEqual(counting.dialShare(at: now.addingTimeInterval(300), calendar: central), 1, accuracy: 1e-9)
        for minute in 1...5 { counting.useAlarm(set: set, seconds: minute * 60, now: now.addingTimeInterval(Double(minute) * 100), calendar: central) }
        XCTAssertEqual(counting.dialShare(at: now.addingTimeInterval(520), calendar: central), 0.75, accuracy: 1e-9)

        // The emergency pass costs nothing and runs down all the same.
        var pass = EarnedTime(owner: .alex, settings: settings, now: now, calendar: central)
        let its = try XCTUnwrap(try pass.useEmergencyPass(now: now, calendar: central).meter?.set)
        for minute in 1...2 { pass.useAlarm(set: its, seconds: minute * 60, now: now.addingTimeInterval(Double(minute) * 100), calendar: central) }
        XCTAssertEqual(pass.dialShare(at: now.addingTimeInterval(210), calendar: central), 0.6, accuracy: 1e-9)
    }

    // MARK: Colours

    func testEverySourceKeepsAColourOfItsOwnBesideThePersons() {
        let sources: [LockDial.Source] = [.lift, .ride, .workout, .steps, .earlier]
        func colours(_ person: UInt32) -> [UInt32] { sources.map { $0.rgb(person: person) } }
        // Alex's blue is like none of the fixed ones: amber, violet, green, and grey for earlier days.
        XCTAssertEqual(colours(0x4DA3FF), [0xFFC83D, 0x4DA3FF, 0xA98BFF, 0x30D158, 0x98989F])
        // Sam's violet is the one tracked workouts have: those step aside, hers stays as it is.
        XCTAssertEqual(colours(0x9B7BFF), [0xFFC83D, 0x9B7BFF, 0x64D2FF, 0x30D158, 0x98989F])
        // Any of the eight colours to choose from: five different ones, no two of them alike, and at most one moved.
        for swatch in PersonColor.swatches {
            let five = colours(swatch.rgb)
            XCTAssertEqual(five[1], swatch.rgb, swatch.name)
            XCTAssertEqual(five[4], 0x98989F)
            XCTAssertLessThanOrEqual(five.filter { $0 == 0x64D2FF }.count, 1, swatch.name)
            for a in 0..<4 { for b in (a + 1)..<4 { XCTAssertFalse(LockDial.Source.alike(five[a], five[b]), "\(swatch.name): \(sources[a]) and \(sources[b])") } }
        }
        let moved = PersonColor.swatches.filter { colours($0.rgb).contains(0x64D2FF) }.map(\.name)
        XCTAssertEqual(moved, ["Mint", "Violet", "Orange", "Gold"])
        // Black, white and grey are nobody's double, and a color too dark to read is lightened as everywhere else.
        XCTAssertEqual(colours(0xFFFFFF)[0], 0xFFC83D)
        XCTAssertFalse(LockDial.Source.alike(0x000000, 0xFF0000))
        XCTAssertEqual(LockDial.Source.ride.rgb(person: 0x101030), PersonColor.legible(0x101030))
        // Around the end of the wheel too: two reds on either side of 0 degrees.
        XCTAssertTrue(LockDial.Source.alike(0xFF4D49, 0xFF4960))
    }

    // MARK: Drawing

    #if canImport(CoreGraphics) && canImport(ImageIO)
    /// The app's fonts, as they sit in the repository (phone/Shared/Fonts).
    private var fonts: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Shared/Fonts")
    }

    /// A picture's pixels, read back as plain RGBA.
    private struct Pixels {
        let width: Int, height: Int
        let bytes: [UInt8]
        init?(_ image: CGImage) {
            width = image.width; height = image.height
            var raw = [UInt8](repeating: 0, count: width * height * 4)
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: &raw, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            bytes = raw
        }
        /// Alpha at a pixel, from the top left.
        func alpha(_ x: Int, _ y: Int) -> UInt8 { bytes[(y * width + x) * 4 + 3] }
        /// How many solid pixels are within a little of this colour.
        func count(_ hex: UInt32) -> Int {
            let want = [UInt8((hex >> 16) & 0xFF), UInt8((hex >> 8) & 0xFF), UInt8(hex & 0xFF)]
            var found = 0
            for at in stride(from: 0, to: bytes.count, by: 4) where bytes[at + 3] == 255 {
                if abs(Int(bytes[at]) - Int(want[0])) <= 3 && abs(Int(bytes[at + 1]) - Int(want[1])) <= 3 && abs(Int(bytes[at + 2]) - Int(want[2])) <= 3 { found += 1 }
            }
            return found
        }
        /// The box around everything drawn, in pixels from the top left.
        var ink: (left: Int, top: Int, right: Int, bottom: Int) {
            var box = (left: width, top: height, right: -1, bottom: -1)
            for y in 0..<height { for x in 0..<width where alpha(x, y) > 0 {
                box = (min(box.left, x), min(box.top, y), max(box.right, x), max(box.bottom, y))
            } }
            return box
        }
    }

    private func png(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    func testThePictureIsASquareIOSShowsWhole() throws {
        let dial = LockDial.make(full, now: now, calendar: central)
        let image = try XCTUnwrap(LockDialPicture.render(dial, fontFolders: [fonts]))
        XCTAssertEqual(image.width, 360, "120 points at 3x: the largest the lock screen shows an icon")
        XCTAssertEqual(image.height, 360)
        let pixels = try XCTUnwrap(Pixels(image))
        // Clear behind the gauge, so it sits on the lock screen's own background with no box round it.
        for (x, y) in [(0, 0), (359, 0), (0, 359), (359, 359), (180, 356)] { XCTAssertEqual(pixels.alpha(x, y), 0, "(\(x), \(y))") }
        // The gauge spans the square's width and is centred top to bottom, to a couple of pixels.
        let ink = pixels.ink
        XCTAssertLessThanOrEqual(ink.left, 6)
        XCTAssertGreaterThanOrEqual(ink.right, 353)
        XCTAssertLessThanOrEqual(abs(ink.top - (359 - ink.bottom)), 6, "top \(ink.top), bottom \(ink.bottom)")
        XCTAssertGreaterThan(ink.top, 0)
        // iOS refuses a lock screen that archives to more than a megabyte; the picture is nearly all of it.
        XCTAssertLessThan(try XCTUnwrap(png(image)).count, 100_000)

        XCTAssertEqual(LockDialPicture.render(dial, scale: 2, fontFolders: [fonts])?.width, 240)
        XCTAssertEqual(LockDialPicture.render(dial, scale: 40, fontFolders: [fonts])?.width, 360, "never a bitmap bigger than the lock screen can use")
        XCTAssertEqual(LockDialPicture.render(dial, scale: 0, fontFolders: [fonts])?.width, 120)
    }

    func testTheGaugeIsLitInTheColoursOfWhatEarned() throws {
        func pixels(_ dial: LockDial) throws -> Pixels { try XCTUnwrap(Pixels(try XCTUnwrap(LockDialPicture.render(dial, fontFolders: [fonts])))) }
        let amber: UInt32 = 0xFFC83D, alex: UInt32 = 0x4AA3FF, sam: UInt32 = 0xFF9A3D, green: UInt32 = 0x30D158, track: UInt32 = 0x2C2C2E, white: UInt32 = 0xFFFFFF

        var picture = try pixels(LockDial.make(full, now: now, calendar: central))
        XCTAssertGreaterThan(picture.count(amber), 2000, "lifting")
        XCTAssertGreaterThan(picture.count(alex), 500, "riding, in Alex's blue")
        XCTAssertGreaterThan(picture.count(green), 8000, "steps")
        XCTAssertGreaterThan(picture.count(green), picture.count(amber), "80 minutes of steps is a longer stretch than 25 of lifting")
        XCTAssertGreaterThan(picture.count(white), 1500, "the figure")
        XCTAssertEqual(picture.count(sam), 0)
        XCTAssertLessThan(picture.count(track), 600, "a full gauge hides its track but for the slivers between colours")

        // Sam's phone: her riding is her orange.
        var hers = EarnedTime(owner: .sam, now: now, calendar: central)
        hers.credit([ride(miles: 9)], now: now, calendar: central)
        picture = try pixels(LockDial.make(hers, now: now, calendar: central))
        XCTAssertGreaterThan(picture.count(sam), 8000)
        XCTAssertEqual(picture.count(alex), 0)

        // Half spent: half the track shows.
        var bank = full
        try bank.unlock(seconds: 57 * 60, now: now, calendar: central)
        picture = try pixels(LockDial.make(bank, now: now, calendar: central))
        XCTAssertGreaterThan(picture.count(track), 5000)
        XCTAssertGreaterThan(picture.count(amber), 800)

        // Nothing banked: no colour at all, and the figure is grey.
        picture = try pixels(LockDial.make(ledger(), now: now, calendar: central))
        for colour in [amber, alex, sam, green, white] { XCTAssertEqual(picture.count(colour), 0) }
        XCTAssertGreaterThan(picture.count(track), 10_000)
        XCTAssertGreaterThan(picture.count(0x98989F), 800, "a grey 0")

        // The bank can't be read: the dumbbell, in soft white, on a dark gauge.
        picture = try pixels(.unreadable)
        XCTAssertGreaterThan(picture.count(0xC7C7CC), 4000)
        XCTAssertEqual(picture.count(white), 0)
        XCTAssertGreaterThan(picture.count(track), 10_000)
    }

    func testItDrawsWithoutTheAppsFonts() throws {
        // The lock-screen extension looks for the app's font files beside itself. If it can't have them the figure
        // is set in a system face: there is still a picture, the same size, with the figure in it.
        XCTAssertEqual(LockDialPicture.figureFace(in: [fonts]), "LeagueGothic-Regular")
        XCTAssertNotEqual(LockDialPicture.figureFace(in: []), "LeagueGothic-Regular")
        let nowhere = URL(fileURLWithPath: "/nonexistent/\(UUID().uuidString)")
        XCTAssertNotEqual(LockDialPicture.figureFace(in: [nowhere]), "LeagueGothic-Regular")

        let dial = LockDial.make(full, now: now, calendar: central)
        for folders in [[], [nowhere], [nowhere, fonts]] {
            let image = try XCTUnwrap(LockDialPicture.render(dial, fontFolders: folders))
            XCTAssertEqual(image.width, 360)
            XCTAssertGreaterThan(try XCTUnwrap(Pixels(image)).count(0xFFFFFF), 1500, "the figure is drawn")
        }
        // Every figure fits inside the ring, whatever its length: nothing white reaches the ring's band.
        for seconds in [60, 9 * 60, 59 * 60, 3600, 105 * 60, 599 * 60, 6000 * 60] {
            let lone = LockDial(banked: seconds, parts: [], owner: .alex)
            for folders in [[fonts], []] {
                let pixels = try XCTUnwrap(Pixels(try XCTUnwrap(LockDialPicture.render(lone, fontFolders: folders))))
                var widest = 0
                for y in 0..<pixels.height { for x in 0..<pixels.width {
                    let at = (y * pixels.width + x) * 4
                    if pixels.bytes[at + 3] == 255, pixels.bytes[at] > 250, pixels.bytes[at + 1] > 250, pixels.bytes[at + 2] > 250 { widest = max(widest, abs(x - 180)) }
                } }
                XCTAssertGreaterThan(widest, 20, "\(seconds) s")
                XCTAssertLessThan(widest, 126, "\(seconds) s: the figure stays clear of the ring")
            }
        }
    }

    func testWritesTheLockScreensWhenAskedTo() throws {
        // Not a check: `HOMEGYM_LOCK_SCREENS_OUT=<folder> swift test --filter testWritesTheLockScreensWhenAskedTo`
        // leaves every lock screen there, its picture as a PNG and its words in lock-screens.json, for looking at
        // and for mock-ups (the real lock screen can't run in the simulator).
        guard let folder = ProcessInfo.processInfo.environment["HOMEGYM_LOCK_SCREENS_OUT"] else { throw XCTSkip("no folder given") }
        let out = URL(fileURLWithPath: folder)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        var lifted = ledger()
        lifted.credit([lift(minutes: 5)], now: now, calendar: central)
        var spent = full
        try spent.unlock(seconds: 45 * 60, now: now, calendar: central)
        var hers = EarnedTime(owner: .sam, now: now, calendar: central)
        hers.credit([lift(minutes: 4), ride(miles: 12), steps(3000)], now: now, calendar: central)
        var kept = ledger(carryOver: true)
        kept.credit([lift(minutes: 5)], now: now, calendar: central)
        kept.credit([.steps(1500, on: tomorrow, calendar: central)], now: tomorrow, calendar: central)
        var used = ledger()
        try used.useEmergencyPass(now: now, calendar: central)
        let later = now.addingTimeInterval(600)
        let screens: [(String, LockScreen)] = [
            ("lift", LockScreen.make(lifted, now: now, calendar: central)),
            ("sent", LockScreen.make(lifted, asked: now.addingTimeInterval(-20), now: now, calendar: central)),
            ("cant-ask", LockScreen.make(lifted, canNotify: false, now: now, calendar: central)),
            ("full", LockScreen.make(full, now: now, calendar: central)),
            ("spent", LockScreen.make(spent, now: now, calendar: central)),
            ("sam", LockScreen.make(hers, now: now, calendar: central)),
            ("carried", LockScreen.make(kept, now: tomorrow, calendar: central)),
            ("empty-pass", LockScreen.make(ledger(), now: now, calendar: central)),
            ("empty-unpaired", LockScreen.make(ledger(), paired: false, now: now, calendar: central)),
            ("empty-used", LockScreen.make(used, now: later, calendar: central)),
            ("empty-used-ios26-5", LockScreen.make(used, opensApp: true, now: later, calendar: central)),
            ("empty-used-code-sent", LockScreen.make(used, codeAsked: later.addingTimeInterval(-10), now: later, calendar: central)),
            ("empty-used-cant-ask", LockScreen.make(used, canNotify: false, now: later, calendar: central)),
            ("empty-used-unpaired", LockScreen.make(used, paired: false, now: later, calendar: central)),
            ("unreadable", .unreadable),
        ]
        var words: [[String: String]] = []
        for (name, screen) in screens {
            let image = try XCTUnwrap(LockDialPicture.render(screen.dial, fontFolders: [fonts]))
            try XCTUnwrap(png(image)).write(to: out.appendingPathComponent("lock-screen-\(name).png"))
            // The same picture as the extension draws it when it can't have the app's fonts.
            let plain = try XCTUnwrap(LockDialPicture.render(screen.dial))
            try XCTUnwrap(png(plain)).write(to: out.appendingPathComponent("lock-screen-\(name)-systemfont.png"))
            words.append(["name": name, "title": screen.title, "subtitle": screen.subtitle, "primary": screen.primary, "secondary": screen.secondary ?? ""])
        }
        try JSONSerialization.data(withJSONObject: words, options: [.prettyPrinted]).write(to: out.appendingPathComponent("lock-screens.json"))
    }
    #endif
}
