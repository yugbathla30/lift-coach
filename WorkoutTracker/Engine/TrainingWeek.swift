import Foundation

enum TrainingWeek {
    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        calendar.firstWeekday = Weekday.monday.rawValue
        return calendar
    }

    static func addingWeeks(_ count: Int, to date: Date) -> Date {
        calendar.date(byAdding: .weekOfYear, value: count, to: date) ?? date
    }

    static func label(for date: Date, includeYear: Bool = false) -> String {
        var style = Date.FormatStyle().month(.abbreviated).day()
        if includeYear { style = style.year() }
        style.timeZone = calendar.timeZone
        return date.formatted(style)
    }

    static func label(for week: DateInterval) -> String {
        let sunday = calendar.date(byAdding: .day, value: -1, to: week.end) ?? week.start
        let spansYears = !calendar.isDate(week.start, equalTo: sunday, toGranularity: .year)
        return "\(label(for: week.start, includeYear: spansYears)) – \(label(for: sunday, includeYear: true))"
    }
}
