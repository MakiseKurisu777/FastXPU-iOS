import Foundation

struct Semester {
    var id: Int
    var nameZh: String
    var startDate: String
    var endDate: String
}

struct CourseUnit {
    var indexNo: Int
    var startTime: Int
    var endTime: Int
}

/// 一条排课：某周次区间、星期几、第几节、地点、教师
struct ScheduleSlot: Equatable {
    var weeks: Set<Int>
    var weekday: Int      // 1=周一 … 7=周日
    var startUnit: Int
    var endUnit: Int
    var place: String
    var teacher: String
    var raw: String
}

struct Lesson: Equatable {
    var id: Int64
    var courseName: String
    var className: String
    var courseProperty: String
    var courseType: String
    var campus: String
    var teacher: String
    var credits: Double
    var periods: Int
    var slots: [ScheduleSlot]
}

struct Timetable: Equatable {
    var semesterId: Int
    var currentWeek: Int
    var weekIndices: [Int]
    var lessons: [Lesson]
}

struct Grade: Equatable {
    var id: Int64
    var semesterId: Int
    var semesterName: String
    var courseName: String
    var courseCode: String
    var lessonName: String
    var minorCourseName: String
    var credits: Double
    var courseType: String
    var courseProperty: String
    var gaGrade: String
    var gp: Double
    var passed: Bool
}

struct Exam: Equatable, Codable {
    var timePlace: String
    var course: String
    var confirmed: String
    var state: String
}

struct StudentInfo {
    var studentId: Int64
    var code: String
    var name: String
    var department: String
    var major: String
    var adminClass: String
    var grade: String
    var education: String
    var campus: String
    var program: String
    var status: String
}

struct Campus {
    var id: Int
    var nameZh: String
}

/// 正方教务。两条通道：
///  - 旧接口 /student/for-std/…：靠 /student/sso/login 落的 SESSION cookie
///  - 微服务 /eams-micro-server|/eams-door/api/v1：靠 federation 落地 URL 里的 idToken
@MainActor
final class JwApi {

    private let portalAt: String
    private let old = Http()
    private let micro = Http()
    private var idToken: String = ""
    private(set) var studentId: Int64 = 0

    init(portalAt: String) { self.portalAt = portalAt }

    // MARK: - 旧接口

    private func ensureOldSession() async throws {
        if old.cookies.find("SESSION") != nil { return }
        _ = try await Portal.sso(portalAt, entry: "\(Const.jw)/student/sso/login", target: old)
    }

    private func oldGet(_ path: String) async throws -> String {
        try await ensureOldSession()
        let hdr = ["Referer": "\(Const.jw)/student/", "X-Requested-With": "XMLHttpRequest"]
        let r = try await old.get(Const.jw + path, headers: hdr)
        if r.body.contains("<title>登入页面</title>") {
            old.cookies.clear()
            try await ensureOldSession()
            return try await old.get(Const.jw + path, headers: hdr).body
        }
        return r.body
    }

    func timetable(semesterId: Int = 147) async throws -> Timetable {
        let body = try await oldGet("/student/for-std/course-table/get-data?bizTypeId=2&semesterId=\(semesterId)")
        let d = JO.parse(body) ?? JO(nil)
        let lessons = d.arr("lessons").map { parseLesson($0) }
        return Timetable(
            semesterId: semesterId,
            currentWeek: d.dict?["currentWeek"] == nil ? 1 : d.int("currentWeek"),
            weekIndices: d.arr("weekIndices").map { $0.asInt },
            lessons: lessons
        )
    }

    private func parseLesson(_ L: JO) -> Lesson {
        let course = L.obj("course")
        let st = L.obj("scheduleText")
        let dtpp = st.obj("dateTimePlacePersonText")
        let raw = dtpp.str("textZh")
        let pi = course.obj("periodInfo")
        var courseName = course.str("nameZh")
        if courseName.isEmpty { courseName = L.str("nameZh") }
        return Lesson(
            id: Int64(L.dbl("id")),
            courseName: courseName,
            className: L.str("nameZh"),
            courseProperty: course.obj("courseProperty").str("nameZh"),
            courseType: course.obj("courseType").str("nameZh"),
            campus: course.obj("campus").str("nameZh"),
            teacher: L.str("teacherAssignmentStr"),
            credits: pi.dbl("credits"),
            periods: pi.int("total"),
            slots: JwApi.parseSlots(raw)
        )
    }

    /// 排课文本按 ; 分段，每段形如
    /// 「1~3(单),4~5,7~9,11~13,15周 星期五 1~2节 临潼校区 C-244 杜国香」
    static func parseSlots(_ text: String) -> [ScheduleSlot] {
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return [] }
        guard let re = try? NSRegularExpression(
            pattern: "^(.+?)周\\s+星期([一二三四五六日])\\s+(\\d+)~(\\d+)节\\s*(.*)$") else { return [] }
        let weekChars = Array("一二三四五六日")
        var out: [ScheduleSlot] = []
        for seg in text.components(separatedBy: ";") {
            let s = seg.trimmingCharacters(in: .whitespaces)
            if s.isEmpty { continue }
            let ns = s as NSString
            guard let m = re.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) else { continue }
            let g = (1...5).map { ns.substring(with: m.range(at: $0)) }
            let rest = g[4].trimmingCharacters(in: .whitespaces)
            // 末尾是教师名（无空格），前面是地点；地点可能为空
            var place = ""
            var teacher = rest
            if let lastSpace = rest.lastIndex(of: " "), rest.distance(from: rest.startIndex, to: lastSpace) > 0 {
                place = String(rest[rest.startIndex..<lastSpace]).trimmingCharacters(in: .whitespaces)
                teacher = String(rest[rest.index(after: lastSpace)...]).trimmingCharacters(in: .whitespaces)
            }
            out.append(ScheduleSlot(
                weeks: parseWeeks(g[0]),
                weekday: (weekChars.firstIndex(of: Character(g[1])) ?? 0) + 1,
                startUnit: Int(g[2]) ?? 1,
                endUnit: Int(g[3]) ?? 1,
                place: place,
                teacher: teacher,
                raw: s
            ))
        }
        return out
    }

    /// 「1~3(单),4~5,7~9,11~13,15」 -> {1,3,4,5,7,8,9,11,12,13,15}
    static func parseWeeks(_ spec: String) -> Set<Int> {
        var out = Set<Int>()
        for part in spec.components(separatedBy: ",") {
            var p = part.trimmingCharacters(in: .whitespaces)
            if p.isEmpty { continue }
            var odd = false, even = false
            if p.hasSuffix("(单)") { odd = true; p = String(p.dropLast(3)) }
            else if p.hasSuffix("(双)") { even = true; p = String(p.dropLast(3)) }
            let range = p.components(separatedBy: "~")
            guard let a = Int(range[0].trimmingCharacters(in: .whitespaces)) else { continue }
            let b = range.count > 1 ? (Int(range[1].trimmingCharacters(in: .whitespaces)) ?? a) : a
            if b < a { continue }
            for w in a...b {
                if odd && w % 2 == 0 { continue }
                if even && w % 2 == 1 { continue }
                out.insert(w)
            }
        }
        return out
    }

    /// 预加载：旧接口 SESSION + 微服务 idToken + 学籍（studentId 缓存上）
    func warm() async throws {
        try await ensureOldSession()
        if studentId == 0 { _ = try await studentInfo() }
    }

    /// 一次返回全部学期成绩。
    func grades() async throws -> [Grade] {
        if studentId == 0 { _ = try await studentInfo() }
        let body = try await oldGet("/student/for-std/grade/sheet/info/\(studentId)")
        let d = JO.parse(body) ?? JO(nil)
        guard let map = d.objOrNil("semesterId2studentGrades")?.dict else { return [] }
        var out: [Grade] = []
        for (_, v) in map {
            guard let arr = v as? [Any] else { continue }
            for item in arr {
                let g = JO(item)
                // 接口里是否有补考 / 重修标识字段还没确认，先把第一条的字段名落日志
                if out.isEmpty, let keys = g.dict?.keys.sorted() {
                    LogStore.i("成绩字段: \(keys.joined(separator: ","))")
                }
                out.append(Grade(
                    id: Int64(g.dbl("id")),
                    semesterId: g.int("semesterId"),
                    semesterName: g.str("semesterName"),
                    courseName: g.str("courseName"),
                    courseCode: g.str("courseCode"),
                    lessonName: g.str("lessonName"),
                    minorCourseName: g.str("minorCourseName"),
                    credits: g.dbl("credits"),
                    courseType: g.str("courseType"),
                    courseProperty: g.str("courseProperty"),
                    gaGrade: g.str("gaGrade"),
                    gp: g.dbl("gp"),
                    passed: g.bool("passed")
                ))
            }
        }
        return out.sorted {
            if $0.semesterId != $1.semesterId { return $0.semesterId > $1.semesterId }
            return $0.courseName < $1.courseName
        }
    }

    /// 考试安排，返回服务端渲染的表格行。
    func exams() async throws -> [Exam] {
        if studentId == 0 { _ = try await studentInfo() }
        let html = try await oldGet("/student/for-std/exam-arrange/info/\(studentId)")
        let opt: NSRegularExpression.Options = [.dotMatchesLineSeparators]
        guard let tableRe = try? NSRegularExpression(pattern: "<table[^>]*id=\"exams\"[^>]*>(.*?)</table>", options: opt),
              let tm = tableRe.firstMatch(in: html, range: NSRange(html.startIndex..<html.endIndex, in: html)),
              let tr = Range(tm.range(at: 1), in: html) else { return [] }
        let tb = String(html[tr])
        let rowRe = try! NSRegularExpression(pattern: "<tr[^>]*>(.*?)</tr>", options: opt)
        let cellRe = try! NSRegularExpression(pattern: "<t[dh][^>]*>(.*?)</t[dh]>", options: opt)
        let tagRe = try! NSRegularExpression(pattern: "<[^>]+>")
        let wsRe = try! NSRegularExpression(pattern: "\\s+")
        var out: [Exam] = []
        for rm in rowRe.matches(in: tb, range: NSRange(tb.startIndex..<tb.endIndex, in: tb)) {
            guard let rr = Range(rm.range(at: 1), in: tb) else { continue }
            let row = String(tb[rr])
            var cells: [String] = []
            for cm in cellRe.matches(in: row, range: NSRange(row.startIndex..<row.endIndex, in: row)) {
                guard let cr = Range(cm.range(at: 1), in: row) else { continue }
                var v = String(row[cr])
                // 日期、时间、考场常被换行标签隔开，直接删除会把数字拼在一起。
                v = v.replacingOccurrences(of: #"<(?:br\b[^>]*|/div|/p)>"#, with: " ", options: [.regularExpression, .caseInsensitive])
                v = v.replacingOccurrences(of: "&nbsp;", with: " ")
                v = tagRe.stringByReplacingMatches(in: v, range: NSRange(v.startIndex..<v.endIndex, in: v), withTemplate: "")
                v = wsRe.stringByReplacingMatches(in: v, range: NSRange(v.startIndex..<v.endIndex, in: v), withTemplate: " ")
                cells.append(v.trimmingCharacters(in: .whitespaces))
            }
            if cells.count >= 5 {
                out.append(Exam(timePlace: cells[0], course: cells[1],
                                confirmed: cells[2], state: cells[4]))
            }
        }
        return out
    }

    // MARK: - 微服务

    private func ensureIdToken(state: String = "eams-student-course-table-app") async throws {
        if !idToken.isEmpty { return }
        let final = try await Portal.sso(
            portalAt,
            entry: "\(Const.jw)/token/federation/federatedCallbackForXpu?state=\(state)",
            target: micro
        )
        guard let t = Portal.match(final, "[?&]idToken=([^&]+)") else {
            throw XpuError("未拿到 idToken: \(String(final.prefix(160)))")
        }
        idToken = t
    }

    private func microGet(_ url: String) async throws -> JO {
        try await ensureIdToken()
        let r = try await micro.get(url, headers: [
            "X-Id-Token": idToken,
            "Authorization": idToken,
            "userToken": idToken,
            "content-type": "application/json;charset=UTF-8",
            "Referer": Const.jw,
            "X-Requested-With": "XMLHttpRequest",
        ])
        let j = JO.parse(r.body) ?? JO(nil)
        if j.dict?["result"] != nil, j.int("result") != 0 {
            let m = j.str("message")
            throw XpuError(m.isEmpty ? "正方微服务失败" : m)
        }
        return j
    }

    private func microArr(_ url: String) async throws -> [JO] {
        let j = try await microGet(url)
        let d = j.obj("data")
        return d.raw is [Any] ? d.list : []
    }

    private var door: String { "\(Const.jw)/eams-door/api/v1" }
    private var api: String { "\(Const.jw)/eams-micro-server/api/v1" }

    func currentSemester() async throws -> Semester {
        let d = try await microGet("\(door)/semester/current-semester").obj("data")
        return Semester(id: d.int("id"), nameZh: d.str("nameZh"),
                        startDate: d.str("startDate"), endDate: d.str("endDate"))
    }

    /// 当前教学周。inSemester=false 时 weekIndex 无意义。
    func currentTeachWeek() async throws -> (Int, Bool) {
        let d = try await microGet("\(door)/calendar/get-current-teach-week").obj("data")
        return (d.int("weekIndex"), d.bool("inSemester"))
    }

    func semesters() async throws -> [Semester] {
        try await microArr("\(door)/calendar/get-all-semesters").map { d in
            Semester(id: d.int("id"), nameZh: d.str("nameZh"),
                     startDate: d.str("startDate"), endDate: d.str("endDate"))
        }
    }

    func studentInfo() async throws -> StudentInfo {
        let arr = try await microArr("\(api)/student/base-info")
        guard let d = arr.first else { throw XpuError("学籍为空") }
        studentId = Int64(d.dbl("studentId"))
        return StudentInfo(
            studentId: studentId,
            code: d.str("code"),
            name: d.str("name"),
            department: d.obj("department").str("nameZh"),
            major: d.obj("major").str("nameZh"),
            adminClass: d.obj("adminclass").str("nameZh"),
            grade: d.str("grade"),
            education: d.obj("education").str("nameZh"),
            campus: d.obj("campus").str("nameZh"),
            program: d.obj("program").str("nameZh"),
            status: d.obj("stdStatus").str("nameZh")
        )
    }

    func campuses() async throws -> [Campus] {
        try await microArr("\(api)/room/place/campus").map { d in
            Campus(id: d.int("id"), nameZh: d.str("nameZh"))
        }
    }

    /// 节次时间表，startTime/endTime 是 HHMM 整数（800 = 08:00）。
    func courseUnits() async throws -> [CourseUnit] {
        try await microArr("\(api)/room/system/course-units").map { d in
            CourseUnit(indexNo: d.int("indexNo"), startTime: d.int("startTime"), endTime: d.int("endTime"))
        }.sorted { $0.indexNo < $1.indexNo }
    }
}
