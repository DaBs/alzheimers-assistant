import Foundation

/// Turns a moment in time into the Danish sentences she hears.
public struct DanishClock: Sendable {
    public let calendar: Calendar
    private static let locale = Locale(identifier: "da_DK")

    public init(timeZone: TimeZone) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Self.locale
        calendar.timeZone = timeZone
        calendar.firstWeekday = 2
        self.calendar = calendar
    }

    private func format(_ date: Date, _ pattern: String) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Self.locale
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = pattern
        return formatter.string(from: date)
    }

    /// "søndag den 13. december 2026"
    public func fullDate(_ date: Date) -> String { format(date, "EEEE 'den' d. MMMM yyyy") }
    /// "søndag"
    public func weekdayName(_ date: Date) -> String { format(date, "EEEE") }
    /// "december"
    public func monthName(_ date: Date) -> String { format(date, "MMMM") }
    /// "2026"
    public func year(_ date: Date) -> String { format(date, "yyyy") }
    /// "19.03", the usual Danish way of writing a time.
    public func time(_ date: Date) -> String { format(date, "H.mm") }

    /// "morgen", "formiddag", "eftermiddag", "aften" or "nat".
    public func partOfDay(_ date: Date) -> String {
        switch calendar.component(.hour, from: date) {
        case 5..<9: return "morgen"
        case 9..<12: return "formiddag"
        case 12..<18: return "eftermiddag"
        case 18..<23: return "aften"
        default: return "nat"
        }
    }

    /// ISO weekday, 1 = Monday ... 7 = Sunday.
    public func isoWeekday(_ date: Date) -> Int {
        (calendar.component(.weekday, from: date) + 5) % 7 + 1
    }

    /// Today's schedule items in time order.
    public func schedule(for date: Date, in items: [AssistantProfile.ScheduleItem]) -> [AssistantProfile.ScheduleItem] {
        let today = isoWeekday(date)
        return items
            .filter { $0.weekdays?.contains(today) ?? true }
            .sorted { $0.time < $1.time }
    }

    /// "Klokken 12.00: Frokost."
    public func spoken(_ item: AssistantProfile.ScheduleItem) -> String {
        "Klokken \(item.time.replacingOccurrences(of: ":", with: ".")): \(item.text)"
    }
}
