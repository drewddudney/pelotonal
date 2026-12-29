import Foundation

/// "Good morning, Alex" by the clock, the same hours on every device of the gym and for the coach.
public enum DayGreeting {
    public static func words(hour: Int) -> String {
        hour < 12 ? "Good morning" : hour < 18 ? "Good afternoon" : "Good evening"
    }

    public static func line(for name: String, at date: Date = Date(), calendar: Calendar = .current) -> String {
        let words = words(hour: calendar.component(.hour, from: date))
        return name.isEmpty ? words : "\(words), \(name)"
    }

    /// When the words or the day change next: noon, six o'clock or midnight. A page that is open waits for this once
    /// instead of looking at the clock.
    public static func next(after date: Date, calendar: Calendar = .current) -> Date {
        [12, 18, 0].compactMap { calendar.nextDate(after: date, matching: DateComponents(hour: $0, minute: 0, second: 0), matchingPolicy: .nextTime) }
            .min() ?? date.addingTimeInterval(3600)
    }
}
