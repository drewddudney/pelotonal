import GymCore
import SwiftUI

enum Theme {
    static let page = Color(uiColor: .systemGroupedBackground)
    static let card = Color(uiColor: .secondarySystemGroupedBackground)
    static let quiet = Color.primary.opacity(0.12)

    /// The accent as a surface: bars, rings, buttons with black type.
    static let amber = Color(hex: 0xFFC83D)
    static let amberDeep = Color(hex: 0xF29A1F)
    /// The accent as type, dark enough to read on a light page.
    static let accent = pair(light: 0x8A5B00, dark: 0xFFC83D)
    static let good = pair(light: 0x1B7F4B, dark: 0x3DD68C)
    static let bad = pair(light: 0xC41E33, dark: 0xFF6B78)
    static let zones = [0x7D93B5, 0x3FA377, 0xF5C451, 0xFF9A3D, 0xE5243B].map { Color(hex: $0) }

    /// Somebody's color as a surface.
    static func fill(_ person: Person) -> Color { Color(hex: person.color) }
    /// The same color as type.
    static func text(_ person: Person) -> Color { pair(light: dark(person.color), dark: person.color) }

    private static func dark(_ color: UInt32) -> UInt32 {
        let parts = [16, 8, 0].map { Double((color >> $0) & 0xFF) }
        let light = parts[0] * 0.299 + parts[1] * 0.587 + parts[2] * 0.114
        let factor = min(1, 95 / max(light, 1))
        return parts.reduce(0) { $0 << 8 | UInt32(($1 * factor).rounded()) }
    }

    private static func pair(light: UInt32, dark: UInt32) -> Color {
        Color(uiColor: UIColor { UIColor(Color(hex: $0.userInterfaceStyle == .dark ? dark : light)) })
    }
}

extension Color {
    /// A color from 0xRRGGBB.
    init(hex: UInt32) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

extension Font {
    /// Figures are always in the rounded system face.
    static func figure(_ style: Font.TextStyle, _ weight: Font.Weight = .bold) -> Font { .system(style, design: .rounded, weight: weight) }
}

// MARK: - Words for numbers

enum Words {
    static func number(_ value: Double?) -> String { value.map { Int($0.rounded()).formatted() } ?? "–" }
    static func pounds(_ value: Double?) -> String { value.map { "\(number($0)) lb" } ?? "–" }
    static func dollars(_ value: Int) -> String { value.formatted(.currency(code: "USD").precision(.fractionLength(0))) }
    static func count(_ number: Int, _ word: String) -> String { "\(number.formatted()) \(word)\(number == 1 ? "" : "s")" }

    /// 8.04M, 124K, 1.2K, 950.
    static func short(_ value: Double?) -> String {
        guard let value else { return "–" }
        switch abs(value) {
        case 999_500...: return String(format: "%.2fM", value / 1_000_000)
        case 9950...: return String(format: "%.0fK", value / 1000)
        case 999.5...: return String(format: "%.1fK", value / 1000)
        default: return number(value)
        }
    }
    /// 5:50 or 1:47:31.
    static func clock(_ seconds: Double?) -> String {
        guard let seconds, seconds > 0 else { return "–" }
        let all = Int(seconds.rounded()), hours = all / 3600
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, all / 60 % 60, all % 60) : String(format: "%d:%02d", all / 60, all % 60)
    }
    /// 32 min or 1 h 5 min.
    static func minutes(_ seconds: Double?) -> String? {
        guard let seconds, seconds > 0 else { return nil }
        let all = max(1, Int((seconds / 60).rounded()))
        return all < 60 ? "\(all) min" : all % 60 == 0 ? "\(all / 60) h" : "\(all / 60) h \(all % 60) min"
    }
    /// "LOWER BODY" and "LowerBody" as "Lower body".
    static func area(_ text: String?) -> String? {
        guard let text, !text.isEmpty else { return nil }
        let spaced = text.contains(" ") || text == text.uppercased() ? text : text.replacing(/([a-z])([A-Z])/) { "\($0.1) \($0.2)" }
        return spaced.prefix(1).uppercased() + spaced.dropFirst().lowercased()
    }
    static func joined(_ parts: [String?]) -> String { parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ") }
}

extension HouseholdCalendar {
    /// "Tue at 7:32 PM" this week, "Nov 12 at 5:06 PM" in the last months, "Nov 12, 2030" before.
    func when(_ date: Date?, now: Date = Date()) -> String {
        guard let date else { return "" }
        let time = date.formatted(style.hour().minute())
        if week(of: now).contains(date) { return "\(date.formatted(style.weekday())) at \(time)" }
        let isRecent = now.timeIntervalSince(date) < 300 * 86_400
        return isRecent ? "\(date.formatted(style.month().day())) at \(time)" : date.formatted(style.month().day().year())
    }
    func day(_ date: Date) -> String { date.formatted(style.month().day()) }
    func monthName(_ date: Date, year: Bool = false) -> String { date.formatted(year ? style.month(.wide).year() : style.month(.wide)) }
    /// "Oct 12 – 18" or "Sep 28 – Oct 4".
    func range(_ days: DateInterval) -> String {
        let last = adding(-1, .day, to: days.end)
        let sameMonth = month(of: days.start) == month(of: last)
        return "\(day(days.start)) – \(sameMonth ? last.formatted(style.day()) : day(last))"
    }
    /// "ends tonight", "1 day left", "6 days left".
    func left(until end: Date, now: Date = Date()) -> String {
        let days = daysLeft(until: end, from: now)
        return days <= 0 ? "ends tonight" : "\(Words.count(days, "day")) left"
    }
}
