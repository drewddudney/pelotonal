import XCTest
@testable import RideCore

/// What every device of the gym agrees on when it draws a person, a day or a machine.
final class LookTests: HomeTestCase {
    // MARK: Colors

    func testInkIsBlackAboveTheSharedLimitAndWhiteBelow() {
        let black = ["Lime", "Mint", "Pink", "Orange", "Gold"], white = ["Blue", "Violet", "Red"]
        for swatch in PersonColor.swatches {
            XCTAssertEqual(PersonColor.ink(on: swatch.rgb), black.contains(swatch.name) ? PersonColor.black : PersonColor.white, swatch.name)
        }
        XCTAssertEqual(PersonColor.swatches.map(\.name), ["Lime", "Mint", "Blue", "Violet", "Pink", "Orange", "Red", "Gold"])
        XCTAssertEqual(Set(PersonColor.swatches.map(\.name)), Set(black + white))
        // Exactly 165 is still white: every device writes "greater than".
        XCTAssertFalse(PersonColor.takesBlack(red: 165, green: 165, blue: 165))
        XCTAssertTrue(PersonColor.takesBlack(red: 166, green: 166, blue: 166))
        XCTAssertEqual(PersonColor.ink(on: 0x4DA3FF), PersonColor.white)
        XCTAssertEqual(PersonColor.ink(on: 0xFFFFFF), PersonColor.black)
    }

    func testColorsStayExactUnlessTheyCannotBeReadOnTheDarkFill() {
        for swatch in PersonColor.swatches { XCTAssertEqual(PersonColor.legible(swatch.rgb), swatch.rgb, swatch.name) }
        XCTAssertEqual(PersonColor.legible(0x4DA3FF), 0x4DA3FF)
        XCTAssertEqual(PersonColor.legible(0x9B7BFF), 0x9B7BFF)
        for dark: UInt32 in [0x000000, 0x0000FF, 0x330000, 0x1C1C1E] {
            let shown = PersonColor.legible(dark)
            XCTAssertNotEqual(shown, dark)
            XCTAssertGreaterThanOrEqual(PersonColor.contrast(shown, 0x1C1C1E), 4.5)
            XCTAssertLessThan(PersonColor.contrast(shown, 0x1C1C1E), 5.2, "no lighter than it has to be")
        }
        XCTAssertEqual(PersonColor.contrast(0x000000, 0xFFFFFF), 21, accuracy: 0.001)
        XCTAssertEqual(PersonColor.contrast(0x50A5FF, 0x50A5FF), 1, accuracy: 0.001)
    }

    func testColorsReadAndWriteAsTheServerSendsThem() {
        XCTAssertEqual(PersonColor.rgb("#4DA3FF"), 0x4DA3FF)
        XCTAssertEqual(PersonColor.rgb("dcff31"), 0xDCFF31)
        for wrong in [nil, "", "#", "#FFF", "#GGGGGG", "#4DA3FF0", "+4DA3F", "４DA3FF"] { XCTAssertNil(PersonColor.rgb(wrong), wrong ?? "nil") }
        XCTAssertEqual(PersonColor.hex(0x0A0B0C), "#0A0B0C")
        XCTAssertEqual(PersonColor.dimmed(0xFFFFFF, to: 0.5), 0x808080)
        XCTAssertEqual(PersonColor.dimmed(0x50A5FF), 0x2C5B8C)
    }

    func testAChooserMarksTheNearestSwatchOnlyWhenItIsTheSameColorToTheEye() {
        XCTAssertEqual(PersonColor.swatch(for: 0x50A5FF)?.name, "Blue")
        XCTAssertEqual(PersonColor.swatch(for: 0x4DA3FF)?.name, "Blue")
        XCTAssertEqual(PersonColor.swatch(for: 0x9B7BFF)?.name, "Violet")
        XCTAssertNil(PersonColor.swatch(for: 0x0000FF))
        XCTAssertNil(PersonColor.swatch(for: 0xFFFFFF))
    }

    // MARK: People and words

    func testInitialsAreTheFirstLettersOfTheFirstAndLastWord() {
        for (name, letters) in ["Alex": "A", "Mary Ann Lee": "ML", "alex": "A", "  Sam   Hill ": "SH", "Alex (alex_2)": "A",
                                "Ana (home) (ana)": "A", "Élodie": "É", "": "", "—": "", "2 Fast": "2F"] {
            XCTAssertEqual(PersonInitials.of(name), letters, name)
        }
    }

    func testTheGreetingChangesAtNoonAndAtSix() {
        XCTAssertEqual((0..<24).filter { DayGreeting.words(hour: $0) == "Good morning" }, Array(0..<12))
        XCTAssertEqual((0..<24).filter { DayGreeting.words(hour: $0) == "Good afternoon" }, Array(12..<18))
        XCTAssertEqual((0..<24).filter { DayGreeting.words(hour: $0) == "Good evening" }, Array(18..<24))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Winnipeg")!
        let noon = calendar.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 12))!
        XCTAssertEqual(DayGreeting.line(for: "Alex", at: noon, calendar: calendar), "Good afternoon, Alex")
        XCTAssertEqual(DayGreeting.line(for: "Alex", at: noon.addingTimeInterval(-1), calendar: calendar), "Good morning, Alex")
        XCTAssertEqual(DayGreeting.line(for: "", at: noon, calendar: calendar), "Good afternoon")
        // An open page waits for the next change once: noon, six, midnight.
        let hours = [-3.0, 0, 5.9, 6, 9].map { DayGreeting.next(after: noon.addingTimeInterval($0 * 3600), calendar: calendar).timeIntervalSince(noon) / 3600 }
        XCTAssertEqual(hours, [0, 6, 6, 12, 12])
    }

    // MARK: Pictures

    func testARideGetsThePictureOfItsNameThenOfItsKind() {
        for (title, mode, scene) in [
            ("Coast Road", "scenic", RideScene.coast), ("Redwoods gravel, early morning", "scenic", .forest), ("Stelvio Pass, Italian Alps", "scenic", .mountain),
            ("Passo di Valparola, Dolomites", "scenic", .mountain), ("Amsterdam’s historic centre", "scenic", .city), ("Istria’s coast, Croatia", "scenic", .coast),
            ("Tokyo Station to Shinjuku", "scenic", .night), ("Scenic · New York, Upper West Side", "scenic", .night), ("Paris along the Seine", "scenic", .city),
            ("Tokyo by Neon", "scenic", .night), ("The Long Climb", "scenic", .mountain), ("Somewhere", "scenic", .coast),
            ("45 min Climb", "class", .studio), ("30 min Beach Ride", "class", .studio), ("Morning Ride", "well", .studio),
            ("Watch and Ride", "watch", .room), ("Tower Race", "game", .own), ("Kart Cup", "game", .race),
            // The server's summary of a machine doesn't say what kind of ride it was.
            ("Free Ride", "free", .ride), ("Velocity Compass", "free", .ride), ("Night Ride", "", .night), ("45 min Climb", "", .ride), ("", "", .ride),
        ] {
            XCTAssertEqual(RideScene(title: title, mode: mode), scene, title)
        }
        HouseholdSeed.use(nil)
        XCTAssertEqual(RideScene(title: "Tower Race", mode: "game"), .race, "a build without a household has no such picture")
    }

    func testARideIsCalledWhatTheBikeCallsIt() {
        for (saved, shown) in [
            ("Free ride", "Free Ride"), ("Scenic ride", "Scenic Ride"), ("Kart Cup", "Kart Cup"), ("Night Ride", "Night Ride"), ("", ""),
            (" Early ride ", "Early ride"), (" ", " "),
            ("45 Min - Hill Ride w/ Weights [LIVE CLASS] - STRONGER | 5.29", "45 Min Hill Ride with Weights"),
            ("30 Min - POWER", "30 Min POWER"), ("Hill Ride with Weights with weights!", "Hill Ride with Weights"),
            ("[LIVE CLASS]", "[LIVE CLASS]"), ("Redwoods gravel, early morning", "Redwoods gravel, early morning"),
        ] {
            XCTAssertEqual(RideTitle.shown(saved), shown, saved)
        }
    }

    func testDrawingsOfMachinesReadAsAnySVGWritesThem() throws {
        let square = try XCTUnwrap(PathData("M10 20H30V40H10Z"))
        XCTAssertEqual(square.steps, [.move(.init(x: 10, y: 20)), .line(.init(x: 30, y: 20)), .line(.init(x: 30, y: 40)),
                                      .line(.init(x: 10, y: 40)), .close])
        XCTAssertEqual(PathData("m10 20h20v20h-20z")?.steps, square.steps)
        XCTAssertEqual(PathData("M10,20 30-5 .5.25")?.steps,
                       [.move(.init(x: 10, y: 20)), .line(.init(x: 30, y: -5)), .line(.init(x: 0.5, y: 0.25))])
        XCTAssertEqual(PathData("M0 0C1 2 3 4 5 6Q7 8 9 1e1")?.steps,
                       [.move(.zero), .curve(.init(x: 1, y: 2), .init(x: 3, y: 4), to: .init(x: 5, y: 6)), .quad(.init(x: 7, y: 8), to: .init(x: 9, y: 10))])
        // After a Z the next relative move starts where the closed part began.
        XCTAssertEqual(PathData("M5 5l10 0zm1 1")?.steps.last, .move(.init(x: 6, y: 6)))
        for wrong in ["", "10 10", "L1 1", "M1", "M1 1X", "M0 0L1", "M0 0Z4", "M0 0A5 5 0 2 1 9 9", "M0 0 #", "M0 0Lnan 1"] {
            XCTAssertNil(PathData(wrong), wrong)
        }
    }

    func testArcsBecomeCurvesOnTheSameCircle() throws {
        // A circle of 5.5 around (-9, 5.5) in two halves, one end written with packed flags.
        for text in ["M-9 0A5.5 5.5 0 1 0 -9 11A5.5 5.5 0 1 0 -9 0Z", "M-9 0a5.5 5.5 0 100 11a5.5 5.5 0 100-11z"] {
            let steps = try XCTUnwrap(PathData(text)).steps
            var at = CGPoint.zero, curves = 0
            for step in steps {
                switch step {
                case .move(let point): at = point
                case .curve(let a, let b, let end):
                    curves += 1
                    for part in stride(from: 0.0, through: 1, by: 0.1) {
                        let s = 1 - part
                        func mix(_ p: CGFloat, _ q: CGFloat, _ r: CGFloat, _ t: CGFloat) -> CGFloat {
                            s * s * s * p + 3 * s * s * part * q + 3 * s * part * part * r + part * part * part * t
                        }
                        let x = mix(at.x, a.x, b.x, end.x), y = mix(at.y, a.y, b.y, end.y)
                        XCTAssertEqual(hypot(x + 9, y - 5.5), 5.5, accuracy: 0.005)
                    }
                    at = end
                default: break
                }
            }
            XCTAssertEqual(curves, 4)
            XCTAssertEqual(at.x, -9, accuracy: 1e-9)
            XCTAssertEqual(at.y, 0, accuracy: 1e-9)
        }
        // Too small for its ends: it grows to a half circle; no size at all is a line.
        guard case .curve? = PathData("M0 0A1 1 0 0 1 10 0")?.steps.last else { return XCTFail("no curve") }
        XCTAssertEqual(PathData("M0 0A0 5 0 0 1 10 0")?.steps.last, .line(.init(x: 10, y: 0)))
    }
}
