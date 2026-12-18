import Foundation

struct Schedule: Codable {
    struct Block: Codable, Hashable {
        let name, room: String
        let day, first: Int
        var last: Int
        let weeks: Set<Int>
        var units: String { first == last ? "\(first)节" : "\(first)–\(last)节" }
    }
    struct Bell: Codable {
        let start, end: Int // minutes after midnight
        static func minute(_ hhmm: Int) -> Int? {
            guard (0...2359).contains(hhmm), hhmm % 100 < 60 else { return nil }
            return hhmm / 100 * 60 + hhmm % 100
        }
        static func clock(_ minute: Int) -> String {
            String(format: "%02d:%02d", minute / 60, minute % 60)
        }
    }
    let firstMonday: Date
    let lastWeek: Int
    let blocks: [Block]
    var bells: [Int: Bell]

    func week(_ date: Date) -> Int {
        let days = CampusDate.calendar.dateComponents([.day], from: firstMonday, to: CampusDate.monday(containing: date)).day ?? 0
        return 1 + days / 7
    }
    func courses(_ date: Date) -> [Block] {
        let number = week(date)
        let rows = blocks.filter { $0.weeks.contains(number) }.sorted {
            ($0.day, $0.first, $0.name) < ($1.day, $1.first, $1.name)
        }
        var result = [Block]()
        for row in rows {
            if let prev = result.last, prev.name == row.name, prev.room == row.room,
               prev.day == row.day, prev.last + 1 >= row.first {
                result[result.count - 1].last = max(prev.last, row.last)
            } else { result.append(row) }
        }
        return result
    }
    func range(_ block: Block, on day: Date) -> Range<Date>? {
        guard let start = bells[block.first]?.start, let end = bells[block.last]?.end, start < end else { return nil }
        let zero = CampusDate.calendar.startOfDay(for: day)
        return zero.addingTimeInterval(Double(start * 60))..<zero.addingTimeInterval(Double(end * 60))
    }
    func changes(from date: Date) -> [Date] {
        var dates: Set<Date> = [date]
        for offset in 0...1 {
            let day = CampusDate.addingDays(offset, to: CampusDate.calendar.startOfDay(for: date))
            dates.insert(day)
            for row in courses(day) where row.day == CampusDate.weekdayIndex(day) {
                if let span = range(row, on: day) {
                    dates.insert(span.lowerBound)
                    dates.insert(span.upperBound)
                }
            }
        }
        return dates.filter { $0 >= date }.sorted()
    }
    #if os(iOS)
    static var file: URL? {
        GroupResolver.selected?.root
            .appendingPathComponent("FastXPU", isDirectory: true)
            .appendingPathComponent("schedule-v1.json")
    }
    static func read() -> Self? {
        guard let file, let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }
    #endif
}
