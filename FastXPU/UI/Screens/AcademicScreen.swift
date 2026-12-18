import SwiftUI

struct AcademicScreen: View {
    var body: some View {
        List {
            Section {
                NavigationLink(value: HomeScreen.Sub.timetable) {
                    HStack { ServiceIcon(symbol: "calendar"); Text("课表") }
                }
                NavigationLink(value: HomeScreen.Sub.grades) {
                    HStack { ServiceIcon(symbol: "graduationcap"); Text("成绩") }
                }
                NavigationLink(value: HomeScreen.Sub.exams) {
                    HStack { ServiceIcon(symbol: "list.bullet.clipboard"); Text("考试") }
                }
            }
        }
        .campusList()
        .navigationTitle("教务")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private let weekdays = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"]

struct TimetableView: View {
    @ObservedObject var vm: AppViewModel
    @Environment(\.pal) private var pal
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage("schedule.grid") private var grid = true
    @AppStorage("schedule.weekend") private var weekend = false
    @State private var showSharing = false
    @State private var week = 0
    private var useGrid: Bool { grid && !typeSize.isAccessibilitySize }
    @State private var day = CampusDate.weekdayIndex(.now)
    @State private var overview: Ui<PortalWeek> = .idle

    var body: some View {
        Group {
            switch overview {
            case .ok(let value):
                Group {
                    if useGrid {
                        WeekGrid(value: value, weekend: weekend)
                            .simultaneousGesture(DragGesture(minimumDistance: 35).onEnded { drag in
                                let x = drag.translation.width
                                guard abs(x) > 65, abs(x) > 2 * abs(drag.translation.height), drag.startLocation.x > 30 else { return }
                                if x < 0, value.week < 20 { week = value.week + 1 }
                                if x > 0, value.week > 1 { week = value.week - 1 }
                            })
                            .refreshable { await refreshNow() }
                    } else { agenda(value) }
                }
                    .safeAreaInset(edge: .top, spacing: 0) {
                        controls(value)
                    }
            case .idle, .loading:
                Loading(text: "正在读取课表…")
            case .err(let message):
                ErrorBox(message: message) { Task { await load(week) } }
            }
        }
        .background(pal.bg.ignoresSafeArea())
        .alert("小组件共享诊断", isPresented: $showSharing) {
            Button("知道了", role: .cancel) {}
        } message: { Text(GroupResolver.diagnostic) }
        .navigationTitle("课表")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("小组件共享诊断", systemImage: "checkmark.shield") { showSharing = true }
                    Picker("显示方式", selection: $grid) {
                        Label("周课表", systemImage: "rectangle.split.3x3").tag(true)
                        Label("列表", systemImage: "list.bullet").tag(false)
                    }
                    if useGrid { Toggle("始终显示周末", isOn: $weekend) }
                    if typeSize.isAccessibilitySize { Text("大字号下自动使用列表") }
                } label: { Label("课表显示方式", systemImage: useGrid ? "rectangle.split.3x3" : "list.bullet") }
            }
            ToolbarItem(placement: .topBarTrailing) {
                RefreshNow { await refreshNow() }
            }
        }
        .sensoryFeedback(.selection, trigger: week)
        .sensoryFeedback(.selection, trigger: grid)
        .task(id: week) { await load(week) }
        .onReceive(vm.$timetable) { phase in
            if week == 0, let value = phase.value,
               CampusDate.parseDay(value.startDate) == CampusDate.monday(containing: .now) {
                overview = .ok(value)
            }
        }
    }

    private func refreshNow() async {
        if await vm.updateSchedule(manual: true) { await load(week) }
    }

    private func load(_ selection: Int) async {
        let hasContent = overview.value != nil
        if !hasContent { overview = .loading }
        do {
            let result = try await vm.fetchTimetable(week: selection)
            guard !Task.isCancelled, selection == week else { return }
            overview = .ok(result)
        } catch {
            guard !Task.isCancelled, selection == week else { return }
            overview = .err(error.localizedDescription)
        }
    }

    private func controls(_ value: PortalWeek) -> some View {
        let monday = CampusDate.parseDay(value.startDate)
        return VStack(spacing: 6) {
            HStack {
                Button {
                    week = value.week - 1
                } label: {
                    Label("上一周", systemImage: "chevron.left")
                        .labelStyle(.iconOnly).frame(width: 44, height: 44)
                }
                .disabled(value.week <= 1)
                Spacer(minLength: 4)
                VStack(spacing: 3) {
                    Text("第 \(value.week) 周").font(.headline)
                    if let monday {
                        Text(CampusDate.Week(containing: monday).title)
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 4)
                Button {
                    week = value.week + 1
                } label: {
                    Label("下一周", systemImage: "chevron.right")
                        .labelStyle(.iconOnly).frame(width: 44, height: 44)
                }
                .disabled(value.week >= 20)
            }
            .buttonStyle(.borderless)
            if useGrid {
                if week != 0 && monday != CampusDate.monday(containing: .now) { Button("回到本周") { week = 0 }.font(.subheadline) }
            } else if typeSize.isAccessibilitySize {
                Picker("查看日期", selection: $day) {
                    Text("整周").tag(0)
                    ForEach(1...7, id: \.self) { index in
                        Text(weekdays[index - 1]).tag(index)
                    }
                }
                .pickerStyle(.menu)
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(spacing: 3) {
                    ForEach(1...7, id: \.self) { index in
                        dayButton(index, monday: monday)
                    }
                }
                HStack {
                    Button(day == 0 ? "按天查看" : "查看整周") {
                        day = day == 0 ? CampusDate.weekdayIndex(.now) : 0
                    }.frame(minHeight: 44)
                    Spacer()
                    if week != 0 || day != CampusDate.weekdayIndex(.now) {
                        Button("回到今天") { day = CampusDate.weekdayIndex(.now); week = 0 }
                    }
                }
                .font(.subheadline)
                .padding(.horizontal, 5)
            }
        }
        .padding(.horizontal, 16).padding(.bottom, 6)
        .background(pal.bg)
    }

    private func dayButton(_ index: Int, monday: Date?) -> some View {
        let date = monday.map { CampusDate.addingDays(index - 1, to: $0) }
        let today = date.map { CampusDate.key($0) == CampusDate.key(.now) } ?? false
        let selected = day == index
        return Button { day = index } label: {
            VStack(spacing: 3) {
                Text(weekdays[index - 1]).font(.caption)
                if let date {
                    Text("\(CampusDate.calendar.component(.day, from: date))")
                        .font(.subheadline.weight(today || selected ? .semibold : .regular))
                        .monospacedDigit()
                }
            }
            .foregroundStyle(selected ? pal.onAccent : (today ? pal.accent : pal.ink))
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(selected ? pal.accent : (today ? pal.accentSoft : .clear),
                        in: RoundedRectangle(cornerRadius: Shape.s))
            .contentShape(Rectangle())
        }
        .pressable()
        .accessibilityLabel(date.map { "\(weekdays[index - 1]) \(CampusDate.short($0))" } ?? weekdays[index - 1])
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    private func agenda(_ value: PortalWeek) -> some View {
        let days = day == 0 ? Array(1...7) : [day]
        let visible = value.courses.filter { days.contains($0.weekday) }
        return List {
            if visible.isEmpty {
                Section {
                    ContentUnavailableView(day == 0 ? "本周没有课" : "这天没有课",
                                           systemImage: "calendar")
                }
            } else {
                ForEach(days, id: \.self) { index in
                    let courses = visible.filter { $0.weekday == index }.sorted {
                        ($0.startUnit, $0.endUnit, $0.name) < ($1.startUnit, $1.endUnit, $1.name)
                    }
                    if !courses.isEmpty {
                        Section {
                            ForEach(Array(courses.enumerated()), id: \.offset) { _, course in
                                NavigationLink {
                                    CourseDetails(course: course, times: value.unitTimes)
                                } label: {
                                    AgendaCourseRow(course: course, times: value.unitTimes)
                                }
                            }
                        } header: {
                            if day == 0 {
                                if let monday = CampusDate.parseDay(value.startDate) {
                                    Text("\(weekdays[index - 1]) · \(CampusDate.short(CampusDate.addingDays(index - 1, to: monday)))")
                                } else {
                                    Text(weekdays[index - 1])
                                }
                            }
                        }
                    }
                }
            }
        }
        .campusList()
        .refreshable { await refreshNow() }
    }
}

private struct WeekGrid: View {
    let value: PortalWeek
    let weekend: Bool
    @Environment(\.pal) private var pal
    @ScaledMetric(relativeTo: .caption) private var height: CGFloat = 66
    private var days: Int { weekend || value.courses.contains { $0.weekday > 5 } ? 7 : 5 }
    private var count: Int { max(8, value.unitTimes.count, value.courses.map(\.endUnit).max() ?? 0) }
    private var monday: Date? { CampusDate.parseDay(value.startDate) }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                HStack(spacing: 3) {
                    Text(monday.map { "\(CampusDate.calendar.component(.month, from: $0))月" } ?? "")
                        .font(.caption.bold()).frame(width: 41)
                    ForEach(1...days, id: \.self) { day in
                        let date = monday.map { CampusDate.addingDays(day - 1, to: $0) }
                        let today = date.map { CampusDate.key($0) == CampusDate.key(.now) } ?? false
                        VStack(spacing: 2) {
                            Text(String(weekdays[day-1].suffix(1))).font(.caption)
                            if let date { Text("\(CampusDate.calendar.component(.day, from: date))").font(.subheadline.bold()) }
                        }
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundStyle(today ? pal.onAccent : pal.inkSub)
                        .background(today ? pal.accent : .clear, in: RoundedRectangle(cornerRadius: 12))
                    }
                }.padding(.bottom, 6)
                HStack(alignment: .top, spacing: 3) {
                    VStack(spacing: 0) {
                        ForEach(1...count, id: \.self) { unit in
                            VStack(spacing: 2) {
                                Text("\(unit)").font(.headline)
                                if value.unitTimes.indices.contains(unit - 1) {
                                    Text(value.unitTimes[unit-1]).font(.caption2).monospacedDigit()
                                        .foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
                                }
                            }.frame(width: 41, height: height)
                        }
                    }
                    ForEach(1...days, id: \.self) { day in column(day) }
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 12)
            .background(pal.surface, in: RoundedRectangle(cornerRadius: Shape.l, style: .continuous))
            .padding(.horizontal, 8)
            if value.courses.isEmpty { Text("本周没有课").foregroundStyle(.secondary).padding() }
        }
    }

    private func groups(_ day: Int) -> [[PortalCourse]] {
        let courses = value.courses.filter { $0.weekday == day }.sorted { $0.startUnit < $1.startUnit }
        var result: [[PortalCourse]] = []
        var end = 0
        for course in courses {
            if course.startUnit <= end && !result.isEmpty { result[result.count - 1].append(course) }
            else { result.append([course]) }
            end = max(end, course.endUnit)
        }
        return result
    }

    private func column(_ day: Int) -> some View {
        let today = monday.map { CampusDate.key(CampusDate.addingDays(day - 1, to: $0)) == CampusDate.key(.now) } ?? false
        return VStack(spacing: 0) {
            ForEach(1...count, id: \.self) { _ in
                Divider().frame(height: height, alignment: .top)
            }
        }
        .frame(maxWidth: .infinity)
        .background(today ? pal.accent.opacity(0.05) : .clear, in: RoundedRectangle(cornerRadius: 10))
        .overlay(alignment: .top) {
            GeometryReader { proxy in
                ForEach(Array(groups(day).enumerated()), id: \.offset) { _, group in
                    let course = group[0]
                    let end = group.map(\.endUnit).max() ?? course.endUnit
                    let span = max(1, end - course.startUnit + 1)
                    let colors: [Color] = [.blue, .orange, .pink, .teal, .purple, .indigo, .green]
                    let color = colors[course.name.utf8.reduce(0) { ($0 * 31 + Int($1)) % colors.count }]
                    NavigationLink {
                        if group.count == 1 {
                            CourseDetails(course: course, times: value.unitTimes)
                        } else {
                            List(Array(group.enumerated()), id: \.offset) { _, item in
                                NavigationLink { CourseDetails(course: item, times: value.unitTimes) }
                                label: { AgendaCourseRow(course: item, times: value.unitTimes) }
                            }.campusList().navigationTitle("重叠课程")
                        }
                    } label: {
                        VStack(spacing: 3) {
                            Capsule().fill(color).frame(height: 4)
                            if group.count > 1 { Text("\(group.count)门").font(.caption.bold()).foregroundStyle(pal.accent) }
                            Spacer(minLength: 0)
                            Text(course.name).font(.caption.bold()).lineLimit(span == 1 ? 2 : 4)
                            if !course.place.isEmpty && span > 1 {
                                Text(course.place).font(.caption2).lineLimit(2)
                            }
                            Spacer(minLength: 0)
                        }
                        .foregroundStyle(pal.ink).multilineTextAlignment(.center)
                        .minimumScaleFactor(0.8).padding(3)
                        .frame(width: proxy.size.width, height: height * CGFloat(span) - 4)
                        .background(color.opacity(0.23), in: RoundedRectangle(cornerRadius: 9))
                        .background(pal.surface, in: RoundedRectangle(cornerRadius: 9))
                        .contentShape(Rectangle())
                    }
                    .pressable()
                    .accessibilityLabel("\(weekdays[day-1])，\(units(course))，\(group.map(\.name).joined(separator: "，"))，\(course.place)")
                    .offset(y: CGFloat(max(0, course.startUnit - 1)) * height + 2)
                }
            }
        }
    }
}

private func units(_ course: PortalCourse) -> String {
    course.startUnit == course.endUnit ? "第 \(course.startUnit) 节" : "第 \(course.startUnit)–\(course.endUnit) 节"
}

private func startTime(_ course: PortalCourse, _ times: [String]) -> String? {
    times.indices.contains(course.startUnit - 1) ? times[course.startUnit - 1] : nil
}

private struct AgendaCourseRow: View {
    let course: PortalCourse
    let times: [String]
    @Environment(\.pal) private var pal
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        layout {
            VStack(alignment: .leading, spacing: 3) {
                if let time = startTime(course, times) {
                    Text(time).font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(pal.accent)
                }
                Text(units(course)).font(.caption).foregroundStyle(.secondary)
            }
            .frame(minWidth: typeSize.isAccessibilitySize ? nil : 72, alignment: .leading)

            VStack(alignment: .leading, spacing: 4) {
                Text(course.name).font(.headline)
                if !course.place.isEmpty {
                    Label(course.place, systemImage: "mappin.and.ellipse")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                if !course.teacher.isEmpty {
                    Label(course.teacher, systemImage: "person")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

private struct CourseDetails: View {
    let course: PortalCourse
    let times: [String]

    var body: some View {
        List {
            Section {
                HStack(spacing: 12) { ServiceIcon(symbol: "book.fill"); Text(course.name).font(.title2.bold()).accessibilityAddTraits(.isHeader) }.padding(.vertical, 6)
                if (1...7).contains(course.weekday) {
                    LabeledContent("星期", value: weekdays[course.weekday - 1])
                }
                LabeledContent("节次", value: units(course))
                if let time = startTime(course, times) { LabeledContent("开始时间", value: time) }
                if !course.place.isEmpty { LabeledContent("上课地点", value: course.place) }
                if !course.campus.isEmpty { LabeledContent("校区", value: course.campus) }
                if !course.teacher.isEmpty { LabeledContent("教师", value: course.teacher) }
                if !course.weeks.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("排课周次").font(.footnote).foregroundStyle(.secondary)
                        Text(course.weeks.replacingOccurrences(of: ",", with: "、"))
                    }
                }
            }
        }
        .campusList()
        .navigationTitle("课程详情")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct GradeView: View {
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
        Group {
            switch vm.grades {
            case .ok(let list):
                if list.isEmpty {
                    EmptyBox(text: "暂无成绩")
                } else {
                    List {
                        ForEach(grouped(list), id: \.0) { semester, grades in
                            Section {
                                ForEach(Array(grades.enumerated()), id: \.offset) { _, grade in
                                    GradeRow(g: grade)
                                }
                            } header: {
                                CardTitle(text: semester, trailing: "\(grades.count) 门")
                                    .textCase(nil)
                            }
                        }
                    }
                    .campusList()
                    .refreshable { await vm.refreshGrades(manual: true) }
                }
            case .idle, .loading:
                Loading()
            case .err(let m):
                ErrorBox(message: m) { vm.loadGrades() }
            }
        }
        .navigationTitle("成绩")
        .toolbar { ToolbarItem(placement: .topBarTrailing) { RefreshNow { await vm.refreshGrades(manual: true) } } }
        .navigationBarTitleDisplayMode(.inline)
        .task { if case .idle = vm.grades { vm.loadGrades() } }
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
                        .font(.subheadline).foregroundStyle(pal.ink)
                    if let t = tag {
                        Text(t).font(.caption2.weight(.medium))
                            .foregroundStyle(pal.warn)
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(pal.warn.opacity(0.14))
                            .clipShape(Capsule())
                    }
                }
                Text("\(g.courseProperty.isEmpty ? g.courseType : g.courseProperty) · \(g.credits) 学分")
                    .font(.footnote).foregroundStyle(pal.inkFaint)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 2) {
                Text(g.gaGrade.isEmpty ? "--" : g.gaGrade)
                    .font(.title3.bold()).monospacedDigit()
                    .foregroundStyle(failed ? pal.bad : pal.accent)
                Text("绩点 \(g.gp)").font(.caption).foregroundStyle(pal.inkFaint)
            }
        }
        .padding(.vertical, 3)
    }
}

// MARK: - 考试

struct ExamView: View {
    @ObservedObject var vm: AppViewModel

    var body: some View {
        Group {
            switch vm.exams {
            case .ok(let list):
                if list.isEmpty {
                    EmptyBox(text: "没有考试安排")
                } else {
                    List {
                        Section("考试安排") {
                            ForEach(Array(list.enumerated()), id: \.offset) { _, exam in
                                NavigationLink {
                                    ExamDetailView(exam: exam)
                                } label: {
                                    ExamRow(e: exam)
                                }
                            }
                        }
                    }
                    .campusList()
                    .refreshable { await vm.refreshExams(manual: true) }
                }
            case .idle, .loading:
                Loading()
            case .err(let m):
                ErrorBox(message: m) { vm.loadExams() }
            }
        }
        .navigationTitle("考试")
        .toolbar { ToolbarItem(placement: .topBarTrailing) { RefreshNow { await vm.refreshExams(manual: true) } } }
        .navigationBarTitleDisplayMode(.inline)
        .task { if case .idle = vm.exams { vm.loadExams() } }
    }
}

private struct ExamRow: View {
    let e: Exam
    @Environment(\.pal) private var pal

    var body: some View {
        let done = e.state.contains("已结束")
        VStack(alignment: .leading, spacing: 5) {
            LabeledContent {
                Text(e.state).font(.caption.bold()).foregroundStyle(done ? pal.inkFaint : pal.ok)
                    .padding(7).background((done ? pal.inkFaint : pal.ok).opacity(0.12), in: Capsule())
            } label: {
                Text(e.displayCourse)
                    .font(.subheadline.weight(.semibold))
            }
            Text(e.timePlace).font(.subheadline).foregroundStyle(.secondary)
            Text("确认状态：\(e.confirmed)").font(.footnote).foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }
}

struct ExamDetailView: View {
    let exam: Exam

    var body: some View {
        List {
            Section {
                HStack(spacing: 12) { ServiceIcon(symbol: "calendar.badge.clock"); Text(exam.displayCourse).font(.title2.bold()).accessibilityAddTraits(.isHeader) }.padding(.vertical, 6)
                if !exam.timePlace.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("时间与地点").font(.footnote).foregroundStyle(.secondary)
                        Text(exam.timePlace)
                    }
                }
                if !exam.state.isEmpty { LabeledContent("考试状态", value: exam.state) }
                if !exam.confirmed.isEmpty { LabeledContent("确认状态", value: exam.confirmed) }
            }
        }
        .campusList()
        .navigationTitle("考试详情")
        .navigationBarTitleDisplayMode(.inline)
    }
}

extension Exam {
    var window: ExamWindow? { ExamWindow(title: displayCourse, text: timePlace) }
    var displayCourse: String {
        course.components(separatedBy: " -->").first?
            .trimmingCharacters(in: .whitespaces) ?? course
    }
}
