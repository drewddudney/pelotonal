import Foundation

// The lock screen's picture. Apple's lock screen over a locked app is a fixed template: an icon, a title, a line of
// text and two buttons, all in the system's font. The icon is the one part an app draws itself, so that is where
// Pelotonal's look goes: a gauge of the bank in the colours of what earned it, with the banked time in League Gothic and
// the app's name at its foot. The Screen Time page and its widgets draw the same gauge (`TimeDial`), and the same
// colours (`Source.rgb`).
//
// What iOS does with the icon. Apple documents none of this; it was read from the lock screen's own layout and code in
// the iOS 26.4 simulator (ScreenTimeUI's BlockingUI-Translucent-iOS and ManagedSettingsUI), and no phone has confirmed
// it:
// - It is shown aspect-fit, never cropped, centred over the title, in a box of at most 120 x 120 points. A picture
//   that isn't square gets empty bands, not a bigger size.
// - A picture over 120 points a side is shrunk to 120 points at the screen's scale before it leaves the extension;
//   a smaller one travels as a PNG of its own pixels. The lock screen reads the PNG back at one pixel a point and
//   fits it to the box, so 360 pixels land one for one on a 3x phone.
// - The whole lock screen, picture included, has to archive to 1,000,000 bytes or less. A bigger one is refused
//   with an error, which presumably leaves Apple's plain screen.
// So the picture is a 120-point square at 3x (a PNG of a few tens of kilobytes), bold enough to read smaller.

/// What the lock screen's picture shows: how much is banked, and what put it there.
public struct LockDial: Equatable, Sendable {
    /// Where a lit stretch of the gauge came from. The order is the gauge's, and the app's: Tonal, Peloton, tracked
    /// workouts (rides and lifts recorded anywhere), steps.
    public enum Source: String, CaseIterable, Sendable {
        case lift, ride, workout, steps
        /// Banked before today, when unused time carries over: none of today's workouts is behind it.
        case earlier

        /// This source's colour wherever earned time is shown: amber for the Tonal, green for steps, violet for
        /// tracked workouts, grey for earlier days. Riding is the person's own colour.
        ///
        /// Anybody can choose any colour, and three of the eight on offer are close to one of the fixed three: Violet
        /// beside "Tracked", Mint beside steps, Gold and Orange beside the Tonal. There the fixed one steps aside, so that
        /// two stretches of a gauge are never the same colour. The person's own never changes.
        public func rgb(person: UInt32) -> UInt32 {
            let fixed: UInt32
            switch self {
            case .lift: fixed = 0xFFC83D
            case .steps: fixed = 0x30D158
            case .workout: fixed = 0xA98BFF
            case .earlier: return 0x98989F
            case .ride: return PersonColor.legible(person)
            }
            return Self.alike(fixed, person) ? 0x64D2FF : fixed
        }

        /// Whether two colours stand so close together on the colour wheel that they read as one in two thin stretches
        /// side by side. A grey is like none of them.
        static func alike(_ one: UInt32, _ other: UInt32) -> Bool {
            guard let a = hue(one), let b = hue(other) else { return false }
            let apart = abs(a - b)
            return min(apart, 360 - apart) < 20
        }

        /// Degrees around the colour wheel.
        private static func hue(_ rgb: UInt32) -> Double? {
            let r = Double(rgb >> 16 & 255), g = Double(rgb >> 8 & 255), b = Double(rgb & 255)
            let top = max(r, g, b), range = top - min(r, g, b)
            guard range > top * 0.15 else { return nil }
            switch top {
            case r: return ((g - b) / range * 60 + 360).truncatingRemainder(dividingBy: 360)
            case g: return (b - r) / range * 60 + 120
            default: return (r - g) / range * 60 + 240
            }
        }
    }

    /// One lit stretch of the gauge.
    public struct Part: Equatable, Sendable {
        public var source: Source
        /// The seconds it put in the bank today (for `.earlier`, what was already there).
        public var seconds: Int
        /// How much of the gauge it lights, 0 to 1.
        public var share: Double
    }

    /// A piece of the figure: a number, or the small unit after it.
    public struct Piece: Equatable, Sendable {
        public var text: String
        public var unit: Bool
    }

    /// Banked seconds. Nil when the bank couldn't be read: the gauge is dark and shows a dumbbell instead of a number.
    public var banked: Int?
    /// The lit stretches, in the gauge's order. Together they light as much of the gauge as is still banked.
    public var parts: [Part]
    /// Whose bank it is: riding is drawn in the rider's colour.
    public var owner: Rider

    /// The picture when the bank can't be read.
    public static let unreadable = LockDial(banked: nil, parts: [], owner: .unassigned)

    /// The picture for a bank as it stands at `now`.
    ///
    /// The whole gauge is today's earnings. When some has been spent it drains by that much, so a bank of 45 minutes
    /// from a day that earned 105 lights three sevenths of it. When more is banked than today earned (time carried
    /// over from earlier days), the gauge is full and the extra is a stretch of its own.
    public static func make(_ saved: EarnedTime, now: Date, calendar: Calendar = .current) -> LockDial {
        let bank = saved.rolled(now: now, calendar: calendar)
        guard bank.hasBank else { return LockDial(banked: max(0, bank.balance), parts: [], owner: bank.owner) }
        // Sums stop at the largest number instead of trapping: this runs in the lock-screen extension, where a
        // crash over a damaged file would leave Apple's plain screen.
        func sum(_ a: Int, _ b: Int) -> Int {
            let (total, over) = a.addingReportingOverflow(b)
            return over ? .max : total
        }
        var today: [Source: Int] = [:]
        for entry in bank.today(now: now, calendar: calendar) where entry.seconds > 0 {
            switch entry.kind {
            case .lift: today[.lift] = sum(today[.lift] ?? 0, entry.seconds)
            case .ride: today[.ride] = sum(today[.ride] ?? 0, entry.seconds)
            case .workout: today[.workout] = sum(today[.workout] ?? 0, entry.seconds)
            case .steps: today[.steps] = sum(today[.steps] ?? 0, entry.seconds)
            case .unlock, .refund, .emergency, .partner, .expired: break
            }
        }
        let earned = today.values.reduce(0, sum)
        let whole = Double(max(bank.balance, earned))
        let kept = earned > bank.balance ? Double(bank.balance) / Double(earned) : 1
        var parts = [Source.lift, .ride, .workout, .steps].compactMap { source in
            today[source].map { Part(source: source, seconds: $0, share: Double($0) / whole * kept) }
        }
        if bank.balance > earned {
            parts.append(Part(source: .earlier, seconds: bank.balance - earned, share: Double(bank.balance - earned) / whole))
        }
        return LockDial(banked: bank.balance, parts: parts, owner: bank.owner)
    }

    /// Whether there is time to show: at least a minute, as everywhere else.
    public var hasBank: Bool { (banked ?? 0) >= EarnedTime.leastBank }

    /// The banked time as the gauge writes it, big numbers with small units: "25 min", "1 h 45 m", "2 h". Empty when
    /// the bank couldn't be read.
    public var figure: [Piece] {
        guard let banked else { return [] }
        let minutes = max(0, banked) / 60
        guard minutes >= 60 else { return [Piece(text: String(minutes), unit: false), Piece(text: "min", unit: true)] }
        let hours = [Piece(text: String(minutes / 60), unit: false), Piece(text: "h", unit: true)]
        return minutes % 60 == 0 ? hours : hours + [Piece(text: String(minutes % 60), unit: false), Piece(text: "m", unit: true)]
    }

    /// The lit stretches as places along the gauge, 0 at its start and 1 at its end, each one starting where the
    /// last stopped. A stretch too short to see is given a little length when there's room for it, so a short walk
    /// beside a long lift still shows its green.
    public var stretches: [(source: Source, from: Double, to: Double)] {
        let lit = parts.filter { $0.share.isFinite && $0.share > 0 }
        guard !lit.isEmpty else { return [] }
        let least = 0.035
        let sum = lit.reduce(0) { $0 + $1.share }
        // Any bank at all lights at least a dot.
        let total = min(1, max(sum, least))
        var lengths = lit.map { $0.share / sum * total }
        let short = lengths.filter { $0 < least }.count
        let long = lengths.filter { $0 >= least }.reduce(0, +)
        let room = total - Double(short) * least
        if short > 0, short < lengths.count, room > 0, long > 0 {
            lengths = lengths.map { $0 < least ? least : $0 / long * room }
        }
        var at = 0.0
        return zip(lit, lengths).map { part, length in
            defer { at += length }
            return (part.source, at, min(1, at + length))
        }
    }
}

extension EarnedTime {
    /// How much of a dial in one colour is lit, 0 to 1: on the Screen Time page, the bar over the tabs, the widgets and
    /// the Live Activity. While the apps are open, what is left of the unlock. Otherwise the bank, against its limit when
    /// it has one, else against what today earned (full when more is there than that, because time was carried over).
    public func dialShare(at now: Date, calendar: Calendar = .current) -> Double {
        let bank = rolled(now: now, calendar: calendar)
        let left = bank.remaining(at: now)
        if left > 0, let window = bank.window {
            if let meter = window.meter { return min(1, Double(meter.left) / Double(max(1, meter.allowance))) }
            return min(1, Double(left) / max(1, window.end.timeIntervalSince(window.start)))
        }
        guard bank.balance > 0 else { return 0 }
        if let cap = bank.settings.capSeconds { return min(1, Double(bank.balance) / Double(max(1, cap))) }
        return min(1, Double(bank.balance) / Double(max(1, bank.earnedToday(now: now, calendar: calendar))))
    }
}

#if canImport(CoreGraphics) && canImport(CoreText)
import CoreGraphics
import CoreText

/// Draws a `LockDial`: the lock screen's picture. Plain CoreGraphics and CoreText, so the lock-screen extension can
/// draw it without UIKit's help and the same code runs in the tests on a Mac.
///
/// The extension that calls this is replaced by Apple's plain lock screen if it crashes or takes too long, so
/// nothing here can trap: every step that can fail returns nil or falls back, and the caller keeps its old symbol
/// for when there is no picture. It draws about twenty shapes and a dozen glyphs into one small bitmap (half a
/// megabyte at 3x).
public enum LockDialPicture {
    /// The picture's side in points: the largest iOS shows a lock screen's icon (see the top of this file).
    public static let side = 120

    /// The app's own font files (phone/Shared/Fonts; the app bundle carries them at its root).
    static let figureFile = "LeagueGothic-Regular.otf"
    static let wordmarkFile = "HankenGrotesk-SemiBold.ttf"
    /// The system's nearest faces to League Gothic, for when its file can't be read: tall, narrow and heavy.
    static let figureStandIns = ["DINCondensed-Bold", "HelveticaNeue-CondensedBlack"]

    // The palette is the app's (phone/Shared/Theme.swift), repeated here as the widgets repeat theirs.
    static let unlit: UInt32 = 0x2C2C2E
    static let white: UInt32 = 0xFFFFFF
    static let soft: UInt32 = 0xC7C7CC
    static let secondary: UInt32 = 0x98989F

    static func color(_ source: LockDial.Source, owner: Rider) -> UInt32 { source.rgb(person: owner.color) }

    // The gauge: three quarters of a circle, open at the bottom where the app's name sits, filling clockwise from the
    // lower left. Points, in a 120-point square with y upward. The ring is as wide as the square and its ink is
    // centred top to bottom.
    private static let center = CGPoint(x: 60, y: 52.1)
    private static let radius: CGFloat = 54
    private static let thickness: CGFloat = 11
    private static func angle(_ place: Double) -> CGFloat { CGFloat((225 - 270 * min(max(place, 0), 1)) * .pi / 180) }
    private static func point(_ place: Double) -> CGPoint {
        CGPoint(x: center.x + radius * cos(angle(place)), y: center.y + radius * sin(angle(place)))
    }

    /// The picture, `side` points square at `scale` pixels a point (1 to 3), on a clear background. `fontFolders` are
    /// where to look for the app's font files; without them the figure is set in a condensed system face. Nil only
    /// when a bitmap can't be made.
    public static func render(_ dial: LockDial, scale: Int = 3, fontFolders: [URL] = []) -> CGImage? {
        let scale = min(max(scale, 1), 3)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: side * scale, height: side * scale, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
        context.setAllowsAntialiasing(true)
        context.setShouldAntialias(true)
        context.textMatrix = .identity

        drawGauge(dial, in: context)
        if dial.banked == nil {
            drawDumbbell(in: context)
        } else {
            drawFigure(dial.figure, lit: dial.hasBank, font: font(figureFile, in: fontFolders, else: figureStandIns), in: context)
        }
        drawWordmark(font: font(wordmarkFile, in: fontFolders, else: []), in: context)
        return context.makeImage()
    }

    /// The name of the face the figure would be set in, to tell whether the app's own font was found.
    static func figureFace(in folders: [URL]) -> String {
        CTFontCopyPostScriptName(font(figureFile, in: folders, else: figureStandIns)) as String
    }

    // MARK: Pieces

    private static func drawGauge(_ dial: LockDial, in context: CGContext) {
        context.setLineWidth(thickness)
        context.setLineCap(.round)
        context.setStrokeColor(rgb(unlit))
        context.addArc(center: center, radius: radius, startAngle: angle(0), endAngle: angle(1), clockwise: true)
        context.strokePath()

        let stretches = dial.stretches
        guard let first = stretches.first, let last = stretches.last else { return }
        // Neighbours are cut square with a sliver of the track between them; only the two outer ends are round.
        let gap = 0.012
        context.setLineCap(.butt)
        for (index, stretch) in stretches.enumerated() {
            let from = stretch.from + (index == 0 ? 0 : gap / 2)
            let to = stretch.to - (index == stretches.count - 1 ? 0 : gap / 2)
            guard to > from else { continue }
            context.setStrokeColor(rgb(color(stretch.source, owner: dial.owner)))
            context.addArc(center: center, radius: radius, startAngle: angle(from), endAngle: angle(to), clockwise: true)
            context.strokePath()
        }
        for (stretch, place) in [(first, first.from), (last, last.to)] {
            let at = point(place)
            context.setFillColor(rgb(color(stretch.source, owner: dial.owner)))
            context.fillEllipse(in: CGRect(x: at.x - thickness / 2, y: at.y - thickness / 2, width: thickness, height: thickness))
        }
    }

    /// The banked time, centred in the ring: numbers in white (grey when nothing is banked), units small and grey
    /// beside them, sized to fit whatever the figure is.
    private static func drawFigure(_ pieces: [LockDial.Piece], lit: Bool, font: CTFont, in context: CGContext) {
        // Laid out at 100 points, then scaled as one drawing to fit.
        let big = CTFontCreateCopyWithAttributes(font, 100, nil, nil)
        let small = CTFontCreateCopyWithAttributes(font, 46, nil, nil)
        var lines: [(line: CTLine, x: CGFloat)] = []
        var cursor: CGFloat = 0
        var left: CGFloat?
        var right: CGFloat = 0
        for (index, piece) in pieces.enumerated() {
            let color = lit ? (piece.unit ? soft : white) : secondary
            let line = self.line(piece.text, font: piece.unit ? small : big, color: color)
            let ink = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
            // A unit sits close to its number; the next number stands off from it.
            if index > 0 { cursor += piece.unit ? 3 : 12 }
            lines.append((line, cursor))
            if ink.width.isFinite, ink.width > 0 {
                if left == nil { left = cursor + ink.minX }
                right = cursor + ink.maxX
            }
            cursor += CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        }
        let cap = CTFontGetCapHeight(big)
        guard let left, right > left, cap > 0 else { return }
        let fit = min(76 / (right - left), 48 / cap)
        guard fit.isFinite, fit > 0 else { return }
        context.saveGState()
        context.translateBy(x: center.x - (left + right) / 2 * fit, y: center.y + 3 - cap * fit / 2)
        context.scaleBy(x: fit, y: fit)
        for (line, x) in lines {
            context.textPosition = CGPoint(x: x, y: 0)
            CTLineDraw(line, context)
        }
        context.restoreGState()
    }

    /// The app's name, in the gap between the gauge's two ends.
    private static func drawWordmark(font: CTFont, in context: CGContext) {
        let sized = CTFontCreateCopyWithAttributes(font, 11, nil, nil)
        let line = self.line("Pelotonal", font: sized, color: soft)
        let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        guard width.isFinite, width > 0 else { return }
        // A wider stand-in face is shrunk to stay clear of the gauge's round ends.
        let fit = min(1, 56 / width)
        context.saveGState()
        context.translateBy(x: center.x - width * fit / 2, y: point(0).y - CTFontGetCapHeight(sized) * fit / 2)
        context.scaleBy(x: fit, y: fit)
        context.textPosition = .zero
        CTLineDraw(line, context)
        context.restoreGState()
    }

    /// Pelotonal's dumbbell, for when there is no number to show.
    private static func drawDumbbell(in context: CGContext) {
        let middle = CGPoint(x: center.x, y: center.y + 3)
        context.setFillColor(rgb(soft))
        func bar(_ x: CGFloat, _ width: CGFloat, _ height: CGFloat, _ corner: CGFloat) {
            let rect = CGRect(x: middle.x + x - width / 2, y: middle.y - height / 2, width: width, height: height)
            context.addPath(CGPath(roundedRect: rect, cornerWidth: corner, cornerHeight: corner, transform: nil))
            context.fillPath()
        }
        bar(0, 30, 6, 3)
        for side: CGFloat in [-1, 1] {
            bar(side * 15, 9, 34, 3.5)
            bar(side * 25.5, 8, 22, 3.5)
        }
    }

    // MARK: Type

    private static func line(_ text: String, font: CTFont, color: UInt32) -> CTLine {
        CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): rgb(color),
        ]))
    }

    /// A font from one of the app's files, read straight from the file (nothing is registered, so nothing lingers
    /// in the process and a second call can't collide with the first). When no folder has the file, the first
    /// system face named in `names` that exists, and failing that the system's bold.
    private static func font(_ file: String, in folders: [URL], else names: [String]) -> CTFont {
        for folder in folders {
            let url = folder.appendingPathComponent(file)
            guard let found = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor],
                  let first = found.first else { continue }
            return CTFontCreateWithFontDescriptor(first, 100, nil)
        }
        for name in names {
            // Asked for a face it doesn't have, CoreText hands back another one without saying so.
            let font = CTFontCreateWithName(name as CFString, 100, nil)
            if (CTFontCopyPostScriptName(font) as String) == name { return font }
        }
        return CTFontCreateUIFontForLanguage(.emphasizedSystem, 100, nil) ?? CTFontCreateWithName("Helvetica-Bold" as CFString, 100, nil)
    }

    private static func rgb(_ hex: UInt32) -> CGColor {
        CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}
#endif
