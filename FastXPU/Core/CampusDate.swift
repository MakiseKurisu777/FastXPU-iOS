import Foundation

/// 校园系统的日期与周次以北京时间为准。
enum CampusDate {
    static let timeZone = TimeZone(identifier: "Asia/Shanghai")!

    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        calendar.firstWeekday = 2
        calendar.minimumDaysInFirstWeek = 4
        return calendar
    }

    static func addingDays(_ days: Int, to date: Date) -> Date {
        calendar.date(byAdding: .day, value: days, to: date) ?? date
    }

    static func weekdayIndex(_ date: Date) -> Int {
        (calendar.component(.weekday, from: date) + 5) % 7 + 1
    }

    static func monday(containing date: Date) -> Date {
        addingDays(1 - weekdayIndex(date), to: calendar.startOfDay(for: date))
    }

    static func key(_ date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    static func parseDay(_ value: String) -> Date? {
        let day = String(value.prefix(10)).replacingOccurrences(of: "/", with: "-")
        let parts = day.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let year = Int(parts[0]), let month = Int(parts[1]), let dayNumber = Int(parts[2]),
              let date = calendar.date(from: DateComponents(year: year, month: month, day: dayNumber)),
              key(date) == day else { return nil }
        return date
    }

    static func short(_ date: Date) -> String {
        "\(calendar.component(.month, from: date))/\(calendar.component(.day, from: date))"
    }

    struct Week {
        let start: Date
        let end: Date

        init(containing date: Date) {
            start = CampusDate.monday(containing: date)
            end = CampusDate.addingDays(6, to: start)
        }

        var title: String { "\(CampusDate.short(start))–\(CampusDate.short(end))" }
        var days: ClosedRange<String> { CampusDate.key(start)...CampusDate.key(end) }
    }
}
