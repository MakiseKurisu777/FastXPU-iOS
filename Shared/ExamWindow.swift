import Foundation

struct ExamWindow: Codable, Equatable {
    let title: String
    let day: Date
    let start: Date?
    let end: Date

    private static let datePattern = try! NSRegularExpression(pattern: #"(?<!\d)(20\d\d)\s*[-./年]\s*(\d{1,2})\s*[-./月]\s*(\d{1,2})(?!\d)"#)
    private static let clockPattern = try! NSRegularExpression(pattern: #"(?<!\d)([01]?\d|2[0-3])\s*[:：]\s*([0-5]\d)(?:[:：]\d\d)?(?!\d)"#)

    init?(title: String, text: String) {
        let value = text.replacingOccurrences(of: "&nbsp;", with: " ") as NSString
        guard let match = Self.datePattern.firstMatch(in: value as String,
                range: NSRange(location: 0, length: value.length)) else { return nil }
        let parts = (1...3).compactMap { Int(value.substring(with: match.range(at: $0))) }
        guard parts.count == 3, let date = CampusDate.parseDay(String(format: "%04d-%02d-%02d", parts[0],parts[1],parts[2])) else { return nil }
        let times = Self.clockPattern.matches(in: value as String, range: NSRange(location: 0, length: value.length)).compactMap { m -> Date? in
            guard let h = Int(value.substring(with: m.range(at: 1))), let min = Int(value.substring(with: m.range(at: 2))) else { return nil }
            return date.addingTimeInterval(TimeInterval(h * 3600 + min * 60))
        }
        self.title = title
        day = date
        start = times.first
        end = times.count >= 2 && times[1] > times[0] ? times[1] : CampusDate.addingDays(1, to: date)
    }

    static func pending(state: String, window: Self?, at date: Date) -> Bool {
        if ["已结束","已考完","已取消","已完成"].contains(where: state.contains) { return false }
        return window.map { date < $0.end } ?? true
    }

    #if os(iOS)
    static var file: URL? { Schedule.file?.deletingLastPathComponent().appendingPathComponent("exams-v1.json") }
    static func read() -> [Self]? {
        guard let file, let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode([Self].self, from: data)
    }
    #endif
}

enum CampusRoute: String {
    case schedule, pay, exams, sign, spending
    var url: URL { URL(string: "fastxpu://" + rawValue)! }
}
