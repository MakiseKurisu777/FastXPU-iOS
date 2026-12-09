import Foundation

/// 统计口径：不按校历死板判断假期，而是看有没有「连续无消费的空档」。
/// 连续 ≥7 天没有一分钱消费，就当这段人不在校（暑假/寒假/离校实习），
/// 从日均/月均的分母里剔除；总额和明细一分不少。
enum ActivityWindow {
    /// 连续多少天无消费算一段空档
    static let idleRunDays = 7

    /// 平均口径
    enum Mode: Int, CaseIterable {
        case full          // 完整：区间全部天数
        case gaps          // 剔除连续 ≥7 天无消费的空档
        case activeOnly    // 只算有消费的日子

        var label: String {
            switch self {
            case .full: return "完整"
            case .gaps: return "剔空档"
            case .activeOnly: return "有消费日"
            }
        }
    }

    struct Gap { var from: String; var to: String; var days: Int }
    struct Result {
        var total: Int        // 区间总天数
        var idle: Int         // 被剔掉的空档天数
        var onCampus: Int     // total - idle
        var active: Int       // 真有消费的天数
        var gaps: [Gap]

        func denom(_ mode: Mode) -> Int {
            switch mode {
            case .full: return max(1, total)
            case .gaps: return max(1, onCampus)
            case .activeOnly: return max(1, active)
            }
        }
    }

    static var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        return c
    }

    static func analyze(daysWithSpend: Set<String>, from: String, to: String) -> Result {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.timeZone = TimeZone(identifier: "Asia/Shanghai")
        guard let a = f.date(from: from), let b = f.date(from: to), a <= b else {
            return Result(total: 30, idle: 0, onCampus: 30, active: 30, gaps: [])
        }
        var total = 0, idle = 0
        var gaps: [Gap] = []
        var runStart: String?
        var runLen = 0
        var cur = a
        while cur <= b {
            total += 1
            let key = f.string(from: cur)
            if daysWithSpend.contains(key) {
                if runLen >= idleRunDays, let s = runStart {
                    gaps.append(Gap(from: s, to: f.string(from: cal.date(byAdding: .day, value: -1, to: cur) ?? cur), days: runLen))
                    idle += runLen
                }
                runStart = nil; runLen = 0
            } else {
                if runStart == nil { runStart = key }
                runLen += 1
            }
            guard let next = cal.date(byAdding: .day, value: 1, to: cur) else { break }
            cur = next
        }
        if runLen >= idleRunDays, let s = runStart {
            gaps.append(Gap(from: s, to: to, days: runLen))
            idle += runLen
        }
        let active = daysWithSpend.filter { $0 >= from && $0 <= to }.count
        return Result(total: total, idle: idle, onCampus: max(1, total - idle), active: max(1, active), gaps: gaps)
    }
}
