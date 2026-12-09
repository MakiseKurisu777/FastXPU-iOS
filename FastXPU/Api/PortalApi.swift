import Foundation

/// 门户原生课表一条排课（/gate/lobby/api/v2/apps/course 已按周过滤）
struct PortalCourse: Equatable {
    var name: String        // kcmc
    var weekday: Int        // zj  1=周一 … 7=周日
    var startUnit: Int      // jc  起始节
    var endUnit: Int        // jc  结束节
    var weeks: String       // qsz 全学期周次原文
    var place: String       // jsmc
    var teacher: String     // lsmc
    var campus: String      // xq
    var code: String        // kcdm
    var type: String        // kclx
    var className: String   // bjmc
    var classroomId: String // classroomId
    var hasStream: Bool     // hasStream 课堂直播
    var canPlay: Bool       // canPlay
}

/// 某一周的课表 + 节次时间 + 周名
struct PortalWeek: Equatable {
    var week: Int
    var weekName: String
    var startDate: String
    var unitTimes: [String]
    var courses: [PortalCourse]
}

struct PortalUser {
    var account: String
    var name: String
    var dept: String
    var phone: String
    var type: String
    var sex: String
}

struct PortalNotice {
    var id: String
    var title: String
    var dept: String
    var createdTime: String
}

struct PortalApp {
    var id: String
    var name: String
    var url: String
    var typeName: String
}

/// 门户原生接口（sz.xpu.edu.cn），只要 Bearer access_token，不走 webvpn。
/// 官方 APK 的 LobbyApi / AuthApi 反编译得到，路径前缀为 gate 与 auth2。
@MainActor
final class PortalApi {

    private let at: String
    private let h = Http()
    private let base = Const.portal

    init(at: String) { self.at = at }

    private func get(_ path: String) async throws -> JO {
        let r = try await h.get(base + path, headers: [
            "Authorization": "Bearer \(at)", "Accept": "application/json",
        ])
        if r.code != 200 { throw XpuError("门户 \(path) -> HTTP \(r.code)") }
        let d = JO.parse(r.body) ?? JO(nil)
        if d.str("status") != "success" {
            let m = d.str("message")
            throw XpuError(m.isEmpty ? "门户返回失败" : m)
        }
        return d
    }

    private func getData(_ path: String) async throws -> JO {
        let d = try await get(path)
        return d.objOrNil("data") ?? JO([Any]())
    }

    // MARK: - 课表

    /// startDate 传该周任意一天，返回该周已过滤的排课
    func courses(startDate: String) async throws -> [PortalCourse] {
        let data = try await getData("/gate/lobby/api/v2/apps/course?startDate=\(startDate)")
        guard data.raw is [Any] else { return [] }
        return data.list.map { o in
            let jc = o.str("jc")                       // "1-2" / "7-8"
            let s = Int(jc.components(separatedBy: "-").first?.trimmingCharacters(in: .whitespaces) ?? "") ?? 1
            let afterSep = jc.components(separatedBy: "-").count > 1
                ? jc.components(separatedBy: "-")[1] : jc
            let e = Int(afterSep.trimmingCharacters(in: .whitespaces)) ?? s
            var place = o.str("jsmc")
            if place.isEmpty { place = o.str("classroomName") }
            return PortalCourse(
                name: o.str("kcmc"),
                weekday: Int(o.str("zj")) ?? 1,
                startUnit: s,
                endUnit: e,
                weeks: o.str("qsz"),
                place: place,
                teacher: o.str("lsmc"),
                campus: o.str("xq"),
                code: o.str("kcdm"),
                type: o.str("kclx"),
                className: o.str("bjmc"),
                classroomId: o.str("classroomId"),
                hasStream: o.bool("hasStream"),
                canPlay: o.bool("canPlay")
            )
        }
    }

    /// 节次起始时间，如 ["08:00","09:00",…]
    func unitTimes() async throws -> [String] {
        let data = try await getData("/gate/lobby/api/v2/apps/courseTime")
        guard data.raw is [Any] else { return [] }
        return data.list.map { $0.asString }
    }

    /// 教学周名，如「第十六周」
    func weekName(startDate: String, endDate: String) async throws -> String {
        let d = try await get("/gate/meet/api/v1/show/weekInSchedule?startDate=\(startDate)&endDate=\(endDate)")
        return d.str("message")
    }

    /// 当前教学周号，从「第十六周」解析；解析不出返回 0
    func currentWeek() async throws -> Int {
        let t = PortalApi.today()
        return PortalApi.cnNum(try await weekName(startDate: t, endDate: t))
    }

    /// 取某一周课表。week<=0 表示当前周。学期起始周一 = 本周一 - (当前周-1)*7。
    func week(_ week: Int = 0) async throws -> PortalWeek {
        let cur = max(1, try await currentWeek())
        let target = week <= 0 ? cur : week
        var monday = PortalApi.mondayOfThisWeek()
        monday = Calendar.current.date(byAdding: .day, value: (target - cur) * 7, to: monday) ?? monday
        let start = PortalApi.fmt(monday)
        let times = (try? await unitTimes()) ?? []
        return PortalWeek(
            week: target,
            weekName: "第 \(target) 周",
            startDate: start,
            unitTimes: times,
            courses: try await courses(startDate: start)
        )
    }

    // MARK: - 其它

    func userInfo() async throws -> PortalUser {
        let o = try await getData("/auth2/api/v1/getUserInfo")
        return PortalUser(
            account: o.str("account"),
            name: o.str("name"),
            dept: o.str("deptName"),
            phone: o.str("phone"),
            type: o.str("type"),
            sex: o.str("sexValue")
        )
    }

    func unreadCount() async throws -> Int {
        try await getData("/gate/message/api/v1/app/message/unread").int("unreadCount")
    }

    func notices(page: Int = 1, pageSize: Int = 20, search: String = "") async throws -> [PortalNotice] {
        let o = try await getData("/gate/notice/api/v1/view/list?page=\(page)&pageSize=\(pageSize)&search=\(search)")
        return o.arr("rows").map { r in
            PortalNotice(id: r.str("id"), title: r.str("title"),
                         dept: r.str("deptName"), createdTime: r.str("createdTime"))
        }
    }

    /// 官方应用清单（含各子系统 SSO 入口）
    func appList(platform: String = "1") async throws -> [PortalApp] {
        let data = try await getData("/gate/lobby/api/v2/apps/list?platform=\(platform)")
        guard data.raw is [Any] else { return [] }
        var out: [PortalApp] = []
        for t in data.list {
            let typeName = t.str("typeName")
            for a in t.arr("appList") {
                out.append(PortalApp(id: a.str("id"), name: a.str("name"),
                                     url: a.str("url"), typeName: typeName))
            }
        }
        return out
    }

    // MARK: - 工具

    static func today() -> String { fmt(Date()) }

    static func mondayOfThisWeek() -> Date {
        var c = Calendar.current
        c.firstWeekday = 2
        let d = c.component(.weekday, from: Date())
        let diff = (d == 1) ? -6 : (2 - d)
        let base = c.date(byAdding: .day, value: diff, to: Date()) ?? Date()
        return c.startOfDay(for: base)
    }

    static func fmt(_ d: Date) -> String {
        let c = Calendar.current
        return String(format: "%04d-%02d-%02d",
                      c.component(.year, from: d),
                      c.component(.month, from: d),
                      c.component(.day, from: d))
    }

    static func cnNum(_ s: String) -> Int {
        guard let re = try? NSRegularExpression(pattern: "第([零一二三四五六七八九十百]+)周"),
              let m = re.firstMatch(in: s, range: NSRange(s.startIndex..<s.endIndex, in: s)),
              let r = Range(m.range(at: 1), in: s) else { return 0 }
        return cn(String(s[r]))
    }

    private static func cn(_ s: String) -> Int {
        let map: [Character: Int] = ["零": 0, "一": 1, "二": 2, "三": 3, "四": 4,
                                     "五": 5, "六": 6, "七": 7, "八": 8, "九": 9]
        if s.isEmpty { return 0 }
        let chars = Array(s)
        if chars.count == 1, let v = map[chars[0]] { return v }
        var total = 0
        var cur = 0
        for ch in chars {
            switch ch {
            case "十": total += (cur == 0 ? 1 : cur) * 10; cur = 0
            case "百": total += (cur == 0 ? 1 : cur) * 100; cur = 0
            default: cur = map[ch] ?? 0
            }
        }
        return total + cur
    }
}
