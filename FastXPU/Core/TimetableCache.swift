import Foundation

/// 正方整学期课表的本地缓存。
///
/// 校外拉一次正方课表要过 webvpn（几十秒），所以：
///  - 首次拉到后落盘，之后冷启动直接读缓存渲染，秒开
///  - 后台再拉一次与缓存比对，有差异才更新缓存和界面
///
/// 存的是整学期数据（不是某一周），切周时本地过滤即可，不再联网。
enum TimetableCache {

    private static let key = "timetable_v1"
    private static let keyAt = "timetable_v1_at"

    static func save(_ tt: Timetable) {
        let d = encode(tt)
        guard JSONSerialization.isValidJSONObject(d),
              let data = try? JSONSerialization.data(withJSONObject: d),
              let s = String(data: data, encoding: .utf8) else { return }
        UserDefaults.standard.set(s, forKey: key)
        UserDefaults.standard.set(Int64(Date().timeIntervalSince1970 * 1000), forKey: keyAt)
    }

    static func load() -> Timetable? {
        guard let raw = UserDefaults.standard.string(forKey: key),
              let d = raw.data(using: .utf8),
              let any = try? JSONSerialization.jsonObject(with: d) else { return nil }
        return decode(JO(any))
    }

    static func savedAt() -> Int64 {
        Int64(UserDefaults.standard.integer(forKey: keyAt))
    }

    static func clear() {
        UserDefaults.standard.removeObject(forKey: key)
        UserDefaults.standard.removeObject(forKey: keyAt)
    }

    /// 结构是否完全一致（用来判断要不要刷新界面）
    static func same(_ a: Timetable?, _ b: Timetable?) -> Bool {
        guard let a, let b else { return false }
        if a.semesterId != b.semesterId || a.currentWeek != b.currentWeek { return false }
        if a.weekIndices != b.weekIndices { return false }
        if a.lessons.count != b.lessons.count { return false }
        for i in a.lessons.indices {
            let x = a.lessons[i], y = b.lessons[i]
            if x.id != y.id || x.courseName != y.courseName || x.teacher != y.teacher { return false }
            if x.slots.count != y.slots.count { return false }
            for k in x.slots.indices {
                let p = x.slots[k], q = y.slots[k]
                if p.weekday != q.weekday || p.startUnit != q.startUnit || p.endUnit != q.endUnit
                    || p.place != q.place || p.weeks != q.weeks { return false }
            }
        }
        return true
    }

    private static func encode(_ tt: Timetable) -> [String: Any] {
        let lessons: [[String: Any]] = tt.lessons.map { L in
            let slots: [[String: Any]] = L.slots.map { s in
                [
                    "weeks": s.weeks.sorted(),
                    "weekday": s.weekday,
                    "startUnit": s.startUnit,
                    "endUnit": s.endUnit,
                    "place": s.place,
                    "teacher": s.teacher,
                    "raw": s.raw,
                ]
            }
            return [
                "id": L.id,
                "courseName": L.courseName,
                "className": L.className,
                "courseProperty": L.courseProperty,
                "courseType": L.courseType,
                "campus": L.campus,
                "teacher": L.teacher,
                "credits": L.credits,
                "periods": L.periods,
                "slots": slots,
            ]
        }
        return [
            "semesterId": tt.semesterId,
            "currentWeek": tt.currentWeek,
            "weekIndices": tt.weekIndices,
            "lessons": lessons,
        ]
    }

    private static func decode(_ o: JO) -> Timetable? {
        let lessons = o.arr("lessons").map { L -> Lesson in
            Lesson(
                id: Int64(L.dbl("id")),
                courseName: L.str("courseName"),
                className: L.str("className"),
                courseProperty: L.str("courseProperty"),
                courseType: L.str("courseType"),
                campus: L.str("campus"),
                teacher: L.str("teacher"),
                credits: L.dbl("credits"),
                periods: L.int("periods"),
                slots: L.arr("slots").map { s in
                    ScheduleSlot(
                        weeks: Set(s.arr("weeks").map { $0.asInt }),
                        weekday: s.int("weekday"),
                        startUnit: s.int("startUnit"),
                        endUnit: s.int("endUnit"),
                        place: s.str("place"),
                        teacher: s.str("teacher"),
                        raw: s.str("raw")
                    )
                }
            )
        }
        return Timetable(
            semesterId: o.int("semesterId"),
            currentWeek: o.int("currentWeek"),
            weekIndices: o.arr("weekIndices").map { $0.asInt },
            lessons: lessons
        )
    }
}
