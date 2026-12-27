import Foundation

/// The server's times: ISO 8601 in UTC or with an offset, with up to six digits after the second. A record may also have
/// only a day; that becomes noon of this phone's day, so it stays the same date everywhere it is shown.
public enum GymDates {
    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { place in
            let value = try place.singleValueContainer()
            let text = try value.decode(String.self)
            guard let date = moment(text) ?? day(text) else {
                throw DecodingError.dataCorruptedError(in: value, debugDescription: "Not a date")
            }
            return date
        }
        return decoder
    }()

    public static func moment(_ text: String) -> Date? {
        guard let end = text.index(text.startIndex, offsetBy: 19, limitedBy: text.endIndex), text[..<end].contains("T") else { return nil }
        var rest = text[end...], fraction = 0.0
        if rest.first == "." {
            let digits = rest.dropFirst().prefix { $0.isNumber }
            fraction = Double("0." + digits) ?? 0
            rest = text[digits.endIndex...]
        }
        let style = Date.ISO8601FormatStyle(timeZoneSeparator: .colon)
        return try? style.parse(String(text[..<end]) + (rest.isEmpty ? "Z" : String(rest))).addingTimeInterval(fraction)
    }

    /// "YYYY-MM-DD" as noon of that day, or nil when there is no such day.
    public static func day(_ text: String, in calendar: Calendar = Calendar(identifier: .gregorian)) -> Date? {
        let parts = text.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.map(\.count) == [4, 2, 2], let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]) else { return nil }
        let wanted = DateComponents(year: year, month: month, day: day, hour: 12)
        guard let date = calendar.date(from: wanted), calendar.date(date, matchesComponents: wanted) else { return nil }
        return date
    }
}

/// The days, weeks and months of one household. They follow the household's time zone, so a ride late in the evening
/// belongs to the same day on every phone, wherever that phone is. Weeks begin on Monday.
public struct HouseholdCalendar: Equatable, Sendable {
    public let zone: TimeZone
    public let calendar: Calendar

    public init(zone: TimeZone) {
        self.zone = zone
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        calendar.firstWeekday = 2
        calendar.minimumDaysInFirstWeek = 4
        self.calendar = calendar
    }

    public func week(of date: Date) -> DateInterval { interval(.weekOfYear, date) }
    public func month(of date: Date) -> DateInterval { interval(.month, date) }
    public func day(of date: Date) -> Date { calendar.startOfDay(for: date) }
    public func adding(_ count: Int, _ unit: Calendar.Component, to date: Date) -> Date {
        calendar.date(byAdding: unit, value: count, to: date) ?? date
    }
    private func interval(_ unit: Calendar.Component, _ date: Date) -> DateInterval {
        calendar.dateInterval(of: unit, for: date) ?? DateInterval(start: day(of: date), duration: 86_400)
    }

    /// 0 for Monday to 6 for Sunday.
    public func weekday(_ date: Date) -> Int { (calendar.component(.weekday, from: date) + 5) % 7 }

    /// "YYYY-MM-DD", the way the server writes days.
    public func name(_ date: Date) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
    /// The start of a day the server named.
    public func date(_ name: String) -> Date? { GymDates.day(name, in: calendar).map(day(of:)) }

    /// "2031-W07": the ISO week a Monday begins.
    public func weekName(_ monday: Date) -> String {
        let c = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: monday)
        return String(format: "%d-W%02d", c.yearForWeekOfYear ?? 0, c.weekOfYear ?? 0)
    }
    /// The first day of "YYYY-MM".
    public func month(_ name: String) -> Date? { date(name + "-01") }

    /// Whole days from today to the end, today not counted: 0 on the last day.
    public func daysLeft(until end: Date, from now: Date) -> Int {
        max(0, (calendar.dateComponents([.day], from: day(of: now), to: end).day ?? 1) - 1)
    }

    /// A style for this household's dates.
    public var style: Date.FormatStyle { Date.FormatStyle(calendar: calendar, timeZone: zone) }
}
