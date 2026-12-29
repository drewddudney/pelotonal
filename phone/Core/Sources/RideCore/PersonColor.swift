import Foundation

/// A person's color on every device of the gym: shown exactly as the server sends it, with one rule for the letters on
/// top. The bike, the Tonal and the gym's page use the same rule and the same eight colors; change them together.
public enum PersonColor {
    public static let black: UInt32 = 0x000000
    public static let white: UInt32 = 0xFFFFFF

    /// Black or white, whichever is written on a surface of this color. Lime, Mint, Pink, Orange and Gold take black;
    /// Blue, Violet and Red take white.
    public static func ink(on rgb: UInt32) -> UInt32 {
        let (r, g, b) = channels(rgb)
        return takesBlack(red: r, green: g, blue: b) ? black : white
    }

    /// The rule itself, on channels from 0 to 255.
    public static func takesBlack(red: Double, green: Double, blue: Double) -> Bool {
        0.299 * red + 0.587 * green + 0.114 * blue > 165
    }

    /// The color for words, lines and circles on the app's dark fills (1C1C1E). The eight colors and most others pass
    /// untouched; one too dark to read is mixed with white until it reaches 4.5:1.
    public static func legible(_ rgb: UInt32) -> UInt32 {
        guard contrast(rgb, fill) < 4.5 else { return rgb }
        let (r, g, b) = channels(rgb)
        for step in 1...50 {
            let mix = Double(step) / 50
            func lighter(_ value: Double) -> UInt32 { UInt32((value + (255 - value) * mix).rounded()) }
            let next = lighter(r) << 16 | lighter(g) << 8 | lighter(b)
            if contrast(next, fill) >= 4.5 { return next }
        }
        return white
    }
    private static let fill: UInt32 = 0x1C1C1E

    /// WCAG contrast of two colors, 1 to 21.
    public static func contrast(_ one: UInt32, _ other: UInt32) -> Double {
        let a = luminance(one), b = luminance(other)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    /// `share` of the color over black, as one flat color: the bars that aren't the chosen one use 0.55.
    public static func dimmed(_ rgb: UInt32, to share: Double = 0.55) -> UInt32 {
        let (r, g, b) = channels(rgb)
        func darker(_ value: Double) -> UInt32 { UInt32((value * min(max(share, 0), 1)).rounded()) }
        return darker(r) << 16 | darker(g) << 8 | darker(b)
    }

    /// "#4DA3FF" (with or without the #). Anything but six hex digits is no color.
    public static func rgb(_ text: String?) -> UInt32? {
        guard var text = text?[...] else { return nil }
        if text.first == "#" { text.removeFirst() }
        guard text.utf8.count == 6, text.allSatisfy(\.isHexDigit) else { return nil }
        return UInt32(text, radix: 16)
    }
    public static func hex(_ rgb: UInt32) -> String { String(format: "#%06X", rgb & 0xFFFFFF) }

    // MARK: The eight colors to choose from

    public struct Swatch: Hashable, Identifiable, Sendable {
        public let name: String
        public let rgb: UInt32
        public var id: UInt32 { rgb }
    }
    /// In the order every chooser shows them.
    public static let swatches = [
        Swatch(name: "Lime", rgb: 0xDCFF31), Swatch(name: "Mint", rgb: 0x38EF97), Swatch(name: "Blue", rgb: 0x50A5FF),
        Swatch(name: "Violet", rgb: 0x9878FF), Swatch(name: "Pink", rgb: 0xFE8498), Swatch(name: "Orange", rgb: 0xFFA416),
        Swatch(name: "Red", rgb: 0xFF4D49), Swatch(name: "Gold", rgb: 0xFFD449),
    ]
    /// The swatch a chooser marks for this color: the nearest, when it's close enough to be the same color to the eye.
    /// Colors chosen on the Tonal before the eight existed are a few steps away from one of them.
    public static func swatch(for rgb: UInt32) -> Swatch? {
        let (r, g, b) = channels(rgb)
        func distance(_ swatch: Swatch) -> Double {
            let (x, y, z) = channels(swatch.rgb)
            return ((r - x) * (r - x) + (g - y) * (g - y) + (b - z) * (b - z)).squareRoot()
        }
        return swatches.min { distance($0) < distance($1) }.flatMap { distance($0) <= 20 ? $0 : nil }
    }

    private static func channels(_ rgb: UInt32) -> (Double, Double, Double) {
        (Double(rgb >> 16 & 255), Double(rgb >> 8 & 255), Double(rgb & 255))
    }
    private static func luminance(_ rgb: UInt32) -> Double {
        func linear(_ value: Double) -> Double {
            let share = value / 255
            return share <= 0.04045 ? share / 12.92 : pow((share + 0.055) / 1.055, 2.4)
        }
        let (r, g, b) = channels(rgb)
        return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
    }
}

/// The letters in a person's circle until there's a picture: the first of the first word and of the last ("Alex" is A,
/// "Mary Ann Lee" is ML). The server sends the same; this is for a phone that hasn't heard from it, or an older one.
public enum PersonInitials {
    public static func of(_ name: String) -> String {
        let words = name.split(whereSeparator: \.isWhitespace)
            .filter { !$0.hasPrefix("(") }   // "Alex (alex_2)": two people with one name
            .compactMap { word in word.first { $0.isLetter || $0.isNumber } }
        guard let first = words.first else { return "" }
        return (words.count > 1 ? "\(first)\(words[words.count - 1])" : "\(first)").uppercased()
    }
}
