import Foundation

@main
enum Regression {
    static func main() throws {
        let monday = CampusDate.parseDay("2026-12-14")!
        let sunday = CampusDate.addingDays(6, to: monday)
        let next = CampusDate.addingDays(7, to: monday)
        let plan = Schedule(firstMonday: monday, lastWeek: 20, blocks: [
            .init(name: "体育", room: "操场", day: 1, first: 3, last: 3, weeks: [1, 3]),
            .init(name: "体育", room: "操场", day: 1, first: 4, last: 4, weeks: [1]),
            .init(name: "物理", room: "A201", day: 7, first: 1, last: 2, weeks: [1]),
            .init(name: "数学", room: "B201", day: 1, first: 1, last: 2, weeks: [2])
        ], bells: [3:.init(start:610,end:660), 4:.init(start:670,end:720)])
        let restored = try JSONDecoder().decode(Schedule.self, from: JSONEncoder().encode(plan))
        let rows = restored.courses(monday)
        precondition(rows.count == 2 && rows[0].last == 4 && rows[1].day == 7)
        precondition(plan.week(sunday) == 1 && plan.week(next) == 2)
        precondition(plan.courses(next).map(\.name) == ["数学"])
        precondition(plan.courses(CampusDate.addingDays(14, to: monday)).first?.last == 3)
        let range = plan.range(rows[0], on: monday)!
        precondition(range.contains(monday.addingTimeInterval(610*60)))
        precondition(!range.contains(monday.addingTimeInterval(720*60)))
        precondition(plan.changes(from: monday).count == 4)
        precondition(plan.changes(from: sunday).contains(next))
        precondition(Schedule.Bell.minute(1260) == nil && Schedule.Bell.minute(1010) == 610)
        precondition(CardSync.authFailure("取 Token 失败失败"))
        precondition(CardSync.authFailure("取 ticket 失败"))
        precondition(!CardSync.authFailure("余额不足"))
        let debit = CardSync.expected(previous: 1200, amounts: [150, 350], recharge: false)
        precondition(debit == 700)
        precondition(CardSync.expected(previous: debit, amounts: [5000], recharge: true) == 5700)
        precondition(CardSync.expected(previous: nil, amounts: [20], recharge: false) == nil)
        precondition(CardSync.status(actual: 1200, expected: debit, elapsed: 2) == .waiting)
        precondition(CardSync.status(actual: 1200, expected: debit, elapsed: 20) == .unverified)
        precondition(CardSync.status(actual: 700, expected: debit, elapsed: 21) == .matched)
        let friday = CampusDate.parseDay("2026-12-18")!
        func pending(_ text: String, _ date: Date, state: String = "未开始") -> Bool {
            ExamWindow.pending(state: state, window: ExamWindow(title: "数学", text: text), at: date)
        }
        precondition(!pending("2026-12-17 09:00-11:00 A102", friday))
        precondition(!pending("2026年12月17日 14：30～16：30", friday))
        precondition(!pending("2026/12/17", friday))
        precondition(pending("2026.12.18", friday.addingTimeInterval(86399)))
        precondition(pending("2026-12-18 星期五 09:00–11:00", friday.addingTimeInterval(39599)))
        precondition(!pending("2026-12-18 星期五 09:00–11:00", friday.addingTimeInterval(39600)))
        precondition(pending("2026-12-19 09:00", friday))
        precondition(!pending("2026-12-19", friday, state: "已取消"))
        precondition(pending("时间待定", friday))
        precondition(pending("2026-02-30", friday))
        precondition(!pending("时间待定", friday, state: "已结束"))
        precondition(CampusRoute.pay.url.absoluteString == "fastxpu://pay")
        precondition(CampusRoute(rawValue: "unknown") == nil)
        print("Exam rollover, time boundaries and routes passed")
        func profile(_ groups: [String]) throws -> Data {
            try PropertyListSerialization.data(fromPropertyList: ["Entitlements": ["com.apple.security.application-groups": groups]], format: .xml, options: 0)
        }
        let host = try profile(["group.b", "group.a", "group.c"])
        let widget = try profile(["group.c", "group.a"])
        precondition(GroupResolver.candidates(preferred: "group.x", host: host, widget: widget) == ["group.a", "group.c"])
        precondition(GroupResolver.candidates(preferred: "group.c", host: host, widget: widget).first == "group.c")
        precondition(GroupResolver.candidates(preferred: "group.x", host: nil, widget: nil) == ["group.x"])
        precondition(GroupResolver.groups(in: Data([1,2,3])) == nil)
        if CommandLine.arguments.contains("--profiles") {
            guard let app = Data(base64Encoded: readLine() ?? ""), let ext = Data(base64Encoded: readLine() ?? "") else {
                throw CocoaError(.fileReadCorruptFile)
            }
            let names = GroupResolver.candidates(preferred: "group.local.fastxpu.ios", host: app, widget: ext)
            precondition(names.count == 5 && names.first?.hasSuffix(".1") == true)
            precondition(names == GroupResolver.candidates(preferred: "group.local.fastxpu.ios", host: ext, widget: nil))
            print("Matched five shared groups in re-signed profiles")
        }
        print("Schedule & card regression checks passed")
    }
}
