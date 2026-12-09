import SwiftUI

private enum AcademicTab: Int, CaseIterable {
    case timetable, grade, exam
    var label: String {
        switch self {
        case .timetable: return "课表"
        case .grade: return "成绩"
        case .exam: return "考试"
        }
    }
}

private let weekdays = ["一", "二", "三", "四", "五", "六", "日"]

private let courseColors: [Color] = [
    Color(0xFF3B82C4), Color(0xFF17A673), Color(0xFFE08A1E), Color(0xFF8E5BD0),
    Color(0xFFD9483B), Color(0xFF0E9AA7), Color(0xFFB0703C), Color(0xFF5A6B7C),
]

struct AcademicScreen: View {
    @ObservedObject var vm: AppViewModel
    @Environment(\.pal) private var pal
    @State private var tab: AcademicTab = .timetable

    var body: some View {
        VStack(spacing: 0) {
            Segmented(labels: AcademicTab.allCases.map(\.label),
                      selected: Binding(
                        get: { tab.rawValue },
                        set: { tab = AcademicTab(rawValue: $0) ?? .timetable }))
                .onChange(of: tab) { _, t in
                    switch t {
                    case .timetable: break   // 课表由 TimetableView 按周自己拉
                    case .grade: vm.loadGrades()
                    case .exam: vm.loadExams()
                    }
                }
            Spacer().frame(height: 8)
            Group {
                switch tab {
                case .timetable: TimetableView(vm: vm)
                case .grade: GradeView(vm: vm)
                case .exam: ExamView(vm: vm)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(pal.bg.ignoresSafeArea())
        .navigationTitle("教务")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - 课表

private struct TimetableView: View {
    @ObservedObject var vm: AppViewModel
    @Environment(\.pal) private var pal
    @State private var week = 0

    var body: some View {
        Group {
            switch vm.timetable {
            case .ok(let w):
                ScrollView {
                    VStack(spacing: 0) {
                        WeekPicker(week: w.week, startDate: w.startDate) { week = $0 }
                        Spacer().frame(height: 6)
                        if w.courses.isEmpty {
                            EmptyBox(text: "第 \(w.week) 周没有课")
                        } else {
                            Grid(w: w)
                        }
                    }
                }
                .refreshable { vm.loadTimetable(week) }
            case .idle, .loading:
                Loading()
            case .err(let m):
                ErrorBox(message: m) { vm.loadTimetable(week) }
            }
        }
        .onAppear { vm.loadTimetable(week) }
        .onChange(of: week) { _, w in vm.loadTimetable(w) }
    }
}

private struct WeekPicker: View {
    let week: Int
    let startDate: String
    let onPick: (Int) -> Void
    @Environment(\.pal) private var pal

    var body: some View {
        HStack {
            Button { if week > 1 { onPick(week - 1) } } label: {
                Text("‹")
                    .font(.system(size: 18))
                    .foregroundStyle(pal.ink)
                    .frame(width: 34, height: 34)
                    .background(pal.fieldBg)
                    .clipShape(RoundedRectangle(cornerRadius: Shape.s))
            }
            .pressable()
            Spacer()
            VStack(spacing: 2) {
                Text("第 \(week) 周")
                    .font(.system(size: 15, weight: .semibold)).foregroundStyle(pal.ink)
                Text("周一起 \(startDate)")
                    .font(.system(size: 11)).foregroundStyle(pal.inkFaint)
            }
            Spacer()
            Button { if week < 20 { onPick(week + 1) } } label: {
                Text("›")
                    .font(.system(size: 18))
                    .foregroundStyle(pal.ink)
                    .frame(width: 34, height: 34)
                    .background(pal.fieldBg)
                    .clipShape(RoundedRectangle(cornerRadius: Shape.s))
            }
            .pressable()
        }
        .padding(.horizontal, 16)
    }
}

private struct Grid: View {
    let w: PortalWeek
    @Environment(\.pal) private var pal

    private static let unitH: CGFloat = 58

    private var maxUnit: Int { w.courses.map(\.endUnit).max() ?? 8 }

    private var colorOf: [String: Color] {
        var seen: [String] = []
        for c in w.courses where !seen.contains(c.name) { seen.append(c.name) }
        var out: [String: Color] = [:]
        for (i, n) in seen.enumerated() { out[n] = courseColors[i % courseColors.count] }
        return out
    }

    private var sortedCourses: [PortalCourse] {
        w.courses.sorted { a, b in
            if a.weekday != b.weekday { return a.weekday < b.weekday }
            return a.startUnit < b.startUnit
        }
    }

    private func slotLabel(_ c: PortalCourse) -> String {
        let day = (c.weekday >= 1 && c.weekday <= weekdays.count) ? weekdays[c.weekday - 1] : "?"
        return "\(day) \(c.startUnit)-\(c.endUnit)节"
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Spacer().frame(width: 26, height: 26)
                ForEach(weekdays, id: \.self) { d in
                    Text(d)
                        .font(.system(size: 12)).foregroundStyle(pal.inkSub)
                        .frame(maxWidth: .infinity)
                        .frame(height: 26)
                }
            }
            ThinDivider()
            HStack(alignment: .top, spacing: 0) {
                VStack(spacing: 0) {
                    ForEach(1...maxUnit, id: \.self) { u in
                        ZStack(alignment: .top) {
                            Text("\(u)").font(.system(size: 11)).foregroundStyle(pal.inkFaint)
                            if u - 1 < w.unitTimes.count {
                                Text(w.unitTimes[u - 1])
                                    .font(.system(size: 8)).foregroundStyle(pal.inkFaint)
                                    .padding(.top, 30)
                            }
                        }
                        .frame(width: 26, height: Grid.unitH)
                    }
                }
                ForEach(1...7, id: \.self) { day in
                    VStack(spacing: 0) {
                        ForEach(Array(dayCells(day).enumerated()), id: \.offset) { _, cell in
                            if let c = cell.course {
                                let col = colorOf[c.name] ?? courseColors[0]
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(c.name)
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(pal.ink)
                                        .lineSpacing(2)
                                        .lineLimit(4)
                                    Text(c.place)
                                        .font(.system(size: 10))
                                        .foregroundStyle(pal.inkSub)
                                        .lineLimit(2)
                                    Text("\(c.startUnit)-\(c.endUnit)节")
                                        .font(.system(size: 9)).foregroundStyle(pal.inkFaint)
                                    Spacer(minLength: 0)
                                }
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                                .padding(5)
                                .background(col.opacity(0.14))
                                .clipShape(RoundedRectangle(cornerRadius: 7))
                                .padding(1.5)
                                .frame(height: Grid.unitH * CGFloat(cell.span))
                            } else {
                                Color.clear
                                    .frame(height: Grid.unitH * CGFloat(cell.span))
                                    .padding(1.5)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            Spacer().frame(height: 10)
            // 底部明细：老师 / 周次 / 类型
            VStack(spacing: 0) {
                ForEach(Array(sortedCourses.enumerated()), id: \.offset) { _, c in
                    HStack(spacing: 0) {
                        Text(slotLabel(c))
                            .font(.system(size: 11)).foregroundStyle(pal.inkFaint)
                            .frame(width: 64, alignment: .leading)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(c.name).font(.system(size: 13)).foregroundStyle(pal.ink)
                            Text("\(c.place) · \(c.teacher)")
                                .font(.system(size: 11)).foregroundStyle(pal.inkSub)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Text(c.weeks).font(.system(size: 10)).foregroundStyle(pal.inkFaint)
                    }
                    .padding(.vertical, 5)
                }
            }
            .padding(.horizontal, 8)
        }
        .padding(.horizontal, 8)
    }

    /// 跨节次的课整块占 span 格；被占掉的节次不再单独画空格子
    private func dayCells(_ day: Int) -> [(course: PortalCourse?, span: Int)] {
        var out: [(PortalCourse?, Int)] = []
        var u = 1
        while u <= maxUnit {
            let c = w.courses.first { $0.weekday == day && $0.startUnit == u }
            let span = min(c.map { $0.endUnit - $0.startUnit + 1 } ?? 1, maxUnit - u + 1)
            out.append((c, max(1, span)))
            u += span
        }
        return out
    }
}

// MARK: - 成绩

private struct GradeView: View {
    @ObservedObject var vm: AppViewModel

    private func grouped(_ list: [Grade]) -> [(String, [Grade])] {
        var order: [String] = []
        var map: [String: [Grade]] = [:]
        for g in list {
            if map[g.semesterName] == nil { order.append(g.semesterName) }
            map[g.semesterName, default: []].append(g)
        }
        return order.map { ($0, map[$0] ?? []) }
    }

    var body: some View {
        switch vm.grades {
        case .ok(let list):
            ScrollView {
                VStack(spacing: 12) {
                    ForEach(grouped(list), id: \.0) { sem, gs in
                        SectionCard {
                            CardTitle(text: sem, trailing: "\(gs.count) 门")
                            Spacer().frame(height: 4)
                            ForEach(Array(gs.enumerated()), id: \.offset) { i, g in
                                if i > 0 { ThinDivider() }
                                GradeRow(g: g)
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 20)
            }
            .refreshable { vm.loadGrades() }
        case .idle, .loading:
            Loading()
        case .err(let m):
            ErrorBox(message: m) { vm.loadGrades() }
        }
    }
}

private struct GradeRow: View {
    let g: Grade
    @Environment(\.pal) private var pal

    private var score: Double? { Double(g.gaGrade) }

    /// 不及格：数字成绩 < 60，或等级制里的「不及格 / 旷考」
    private var failed: Bool {
        if let s = score { return s < 60 }
        if g.gaGrade.contains("不及格") || g.gaGrade.contains("旷考") { return true }
        return !g.passed
    }

    /// 补考 / 重修标注（接口没有专门字段，先按名称里的字样识别）
    private var tag: String? {
        let s = g.courseName + g.lessonName + g.minorCourseName + g.courseProperty
        if s.contains("重修") { return "重修" }
        if s.contains("补考") { return "补考" }
        return nil
    }

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(g.courseName + (g.minorCourseName.isEmpty ? "" : " · \(g.minorCourseName)"))
                        .font(.system(size: 14)).foregroundStyle(pal.ink)
                    if let t = tag {
                        Text(t).font(.system(size: 10, weight: .medium))
                            .foregroundStyle(pal.warn)
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(pal.warn.opacity(0.14))
                            .clipShape(Capsule())
                    }
                }
                Text("\(g.courseProperty.isEmpty ? g.courseType : g.courseProperty) · \(g.credits) 学分")
                    .font(.system(size: 12)).foregroundStyle(pal.inkFaint)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 2) {
                Text(g.gaGrade.isEmpty ? "--" : g.gaGrade)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(failed ? pal.bad : pal.ok)
                Text("绩点 \(g.gp)").font(.system(size: 11)).foregroundStyle(pal.inkFaint)
            }
        }
        .padding(.vertical, 10)
    }
}

// MARK: - 考试

private struct ExamView: View {
    @ObservedObject var vm: AppViewModel

    var body: some View {
        switch vm.exams {
        case .ok(let list):
            if list.isEmpty {
                EmptyBox(text: "没有考试安排")
            } else {
                ScrollView {
                    VStack(spacing: 10) {
                        ForEach(Array(list.enumerated()), id: \.offset) { _, e in
                            ExamCard(e: e)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 20)
                }
                .refreshable { vm.loadExams() }
            }
        case .idle, .loading:
            Loading()
        case .err(let m):
            ErrorBox(message: m) { vm.loadExams() }
        }
    }
}

private struct ExamCard: View {
    let e: Exam
    @Environment(\.pal) private var pal

    var body: some View {
        let done = e.state.contains("已结束")
        SectionCard {
            HStack {
                Text(e.course.components(separatedBy: " -->").first?
                        .trimmingCharacters(in: .whitespaces) ?? e.course)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(pal.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(e.state)
                    .font(.system(size: 11))
                    .foregroundStyle(done ? pal.inkFaint : pal.ok)
            }
            Spacer().frame(height: 8)
            Text(e.timePlace).font(.system(size: 13)).foregroundStyle(pal.inkSub)
            Spacer().frame(height: 4)
            Text("确认状态：\(e.confirmed)").font(.system(size: 12)).foregroundStyle(pal.inkFaint)
        }
    }
}
