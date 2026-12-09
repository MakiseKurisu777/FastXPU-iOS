import SwiftUI

/// 主页：功能入口 → 今天的课表 → 未考考试 → 未完成待办。
/// 走系统 NavigationStack：系统返回按钮、左缘侧滑返回、转场动画都由系统提供。
struct HomeScreen: View {
    @ObservedObject var vm: AppViewModel
    @Environment(\.pal) private var pal
    @State private var path: [Sub] = []
    @ObservedObject private var stage = StageBus.shared

    enum Sub: String, Identifiable, Hashable {
        case pay, bath, academic, wz, dorm, net, sign, leave, log, yearly, recharge, profile
        var id: String { rawValue }
    }

    fileprivate struct Entry: Identifiable {
        let sub: Sub
        let label: String
        let hint: String
        let icon: String
        var id: String { sub.rawValue }
    }

    fileprivate static let entries: [Entry] = [
        Entry(sub: .pay, label: "付款", hint: "付款码 · 余额", icon: "creditcard"),
        Entry(sub: .bath, label: "浴室", hint: "用水码 · 消费", icon: "shower"),
        Entry(sub: .academic, label: "教务", hint: "课表 · 成绩", icon: "graduationcap"),
        Entry(sub: .wz, label: "学工", hint: "签到 · 请假", icon: "list.bullet.clipboard"),
        Entry(sub: .dorm, label: "宿舍", hint: "电费 · 室友", icon: "bed.double"),
        Entry(sub: .net, label: "校园网", hint: "设备 · 流量", icon: "antenna.radiowaves.left.and.right"),
    ]

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(spacing: 12) {
                    if vm.preloading { PreloadBar(vm: vm, stage: stage.text) }
                    FunctionGrid()
                    TodayTimetable(vm: vm)
                    ExamTodoCard(vm: vm)
                    TodoCard(vm: vm)
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .background(pal.bg.ignoresSafeArea())
            .navigationTitle("Fast XPU")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink(value: Sub.log) {
                        Image(systemName: "doc.text.magnifyingglass")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink(value: Sub.profile) {
                        Image(systemName: "person.crop.circle")
                    }
                }
            }
            .navigationDestination(for: Sub.self) { subView($0) }
            .task {
                // 等预加载先跑，别和它抢 SSO 串行闸门
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                if Task.isCancelled { return }
                // 只在还没加载过时才拉：从二级页返回时不重新 loading，卡片不会闪一下
                if case .idle = vm.exams { vm.loadExams() }
                if case .idle = vm.signs { vm.loadSigns() }
            }
        }
    }

    @ViewBuilder
    private func subView(_ s: Sub) -> some View {
        switch s {
        case .pay:
            PayScreen(vm: vm) {
                vm.openOfficialRecharge()
                path.append(.recharge)
            }
        case .bath:
            BathScreen(vm: vm)
        case .academic:
            AcademicScreen(vm: vm)
        case .wz:
            campusView(0)
        case .dorm:
            campusView(1)
        case .net:
            campusView(2)
        case .sign:
            SignScreen(vm: vm)
        case .leave:
            LeaveScreen(vm: vm)
        case .log:
            LogScreen()
        case .profile:
            ProfileScreen(vm: vm)
        case .recharge:
            switch vm.official {
            case .ok(let o):
                OfficialWebView(page: o) { vm.clearOfficial() }
            case .idle, .loading:
                Loading(text: "正在准备官方充值页…")
            case .err(let m):
                ErrorBox(message: m) { vm.openOfficialRecharge() }
            }
        case .yearly:
            switch vm.yearly {
            case .ok(let url):
                YearlyScreen(url: url) { vm.clearYearly() }
            case .idle, .loading:
                Loading(text: "正在授权…")
            case .err(let m):
                ErrorBox(message: m) { vm.openYearly() }
            }
        }
    }

    /// 校园三块入口共用一个页面，只是进来时停在哪个 tab 不同
    @ViewBuilder
    private func campusView(_ initialTab: Int) -> some View {
        CampusScreen(vm: vm, initialTab: initialTab,
                     onSign: { path.append(.sign) },
                     onLeave: { path.append(.leave) },
                     onLog: { path.append(.log) },
                     onYearly: { vm.openYearly(); path.append(.yearly) })
    }
}

/// 预加载进度：只有真正在跑的时候才占位置
private struct PreloadBar: View {
    @ObservedObject var vm: AppViewModel
    let stage: String
    @Environment(\.pal) private var pal

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Rectangle().fill(pal.divider)
                    Rectangle()
                        .fill(pal.accent)
                        .frame(width: g.size.width * (vm.preloadTotal > 0
                                                      ? CGFloat(vm.preloadDone) / CGFloat(vm.preloadTotal) : 0))
                }
            }
            .frame(height: 3)
            Text(stage).font(.system(size: 12)).foregroundStyle(pal.inkSub)
        }
        .padding(.vertical, 8)
    }
}

/// 六个功能入口，3×2，用系统 NavigationLink（自带按压高亮与 push 转场）
private struct FunctionGrid: View {
    @Environment(\.pal) private var pal

    private static let rows: [[HomeScreen.Entry]] = {
        let all = HomeScreen.entries
        return stride(from: 0, to: all.count, by: 3).map {
            Array(all[$0..<min($0 + 3, all.count)])
        }
    }()

    var body: some View {
        VStack(spacing: 12) {
            ForEach(Array(FunctionGrid.rows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: 12) {
                    ForEach(row) { e in
                        NavigationLink(value: e.sub) {
                            VStack(alignment: .leading, spacing: 0) {
                                Image(systemName: e.icon)
                                    .font(.system(size: 20))
                                    .foregroundStyle(pal.accent)
                                    .frame(width: 36, height: 36)
                                    .background(pal.accentSoft)
                                    .clipShape(RoundedRectangle(cornerRadius: Shape.s))
                                Spacer().frame(height: 12)
                                Text(e.label)
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(pal.ink)
                                Spacer().frame(height: 2)
                                Text(e.hint)
                                    .font(.system(size: 12))
                                    .foregroundStyle(pal.inkFaint)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.85)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(14)
                            .background(pal.surface)
                            .clipShape(RoundedRectangle(cornerRadius: Shape.m))
                        }
                        .buttonStyle(PressableStyle())
                    }
                }
            }
        }
    }
}

/// 今天的课：先读缓存秒开，再后台对账
private struct TodayTimetable: View {
    @ObservedObject var vm: AppViewModel
    @Environment(\.pal) private var pal

    private static func todayWeekday() -> Int {
        let w = Calendar.current.component(.weekday, from: Date())
        return w == 1 ? 7 : w - 1
    }

    private var content: some View {
        Group {
            switch vm.timetable {
            case .ok(let pw):
                let todays = pw.courses
                    .filter { $0.weekday == TodayTimetable.todayWeekday() }
                    .sorted { $0.startUnit < $1.startUnit }
                HStack {
                    Text("今天").font(.system(size: 15, weight: .medium)).foregroundStyle(pal.ink)
                    Spacer()
                    Text("\(pw.weekName) · \(pw.startDate)")
                        .font(.system(size: 12)).foregroundStyle(pal.inkFaint)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold)).foregroundStyle(pal.inkFaint)
                }
                Spacer().frame(height: 8)
                if todays.isEmpty {
                    Text("今天没课").font(.system(size: 14)).foregroundStyle(pal.inkSub)
                } else {
                    ForEach(Array(todays.enumerated()), id: \.offset) { i, c in
                        if i > 0 {
                            Spacer().frame(height: 8)
                            ThinDivider()
                            Spacer().frame(height: 8)
                        }
                        CourseRow(c: c, unitTimes: pw.unitTimes)
                    }
                }
            case .idle, .loading:
                Text("正在加载课表…").font(.system(size: 15, weight: .medium)).foregroundStyle(pal.ink)
                Spacer().frame(height: 8)
                ProgressView().tint(pal.accent)
            case .err(let m):
                Text("课表加载失败").font(.system(size: 15, weight: .medium)).foregroundStyle(pal.ink)
                Spacer().frame(height: 4)
                Text(m).font(.system(size: 12)).foregroundStyle(pal.inkSub)
                Spacer().frame(height: 12)
                GhostButton("重试") { vm.loadTimetable(0) }
            }
        }
    }

    var body: some View {
        Group {
            if case .ok = vm.timetable {
                // 课表已加载：整块可点，进课表详情
                NavigationLink(value: HomeScreen.Sub.academic) {
                    SectionCard { content }
                }
                .pressable()
            } else {
                SectionCard { content }
            }
        }
        .onAppear {
            // 只有还没数据时才拉；从二级页返回不再重新 loading，卡片不闪
            if case .idle = vm.timetable {
                vm.loadTimetable(0)
                vm.refreshTimetable()
            }
        }
    }
}

/// 未考考试：有才显示，没有就整块不占位。state 含「已结束」视为已考完。
private struct ExamTodoCard: View {
    @ObservedObject var vm: AppViewModel
    @Environment(\.pal) private var pal

    var body: some View {
        let pending = (vm.exams.value ?? []).filter { !$0.state.contains("已结束") }
        if !pending.isEmpty {
            SectionCard {
                HStack {
                    Text("未考考试").font(.system(size: 15, weight: .medium)).foregroundStyle(pal.ink)
                    Spacer()
                    Text("\(pending.count) 场").font(.system(size: 12)).foregroundStyle(pal.inkFaint)
                }
                Spacer().frame(height: 6)
                ForEach(Array(pending.prefix(3).enumerated()), id: \.offset) { i, e in
                    if i > 0 { ThinDivider() }
                    NavigationLink(value: HomeScreen.Sub.academic) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(e.course.components(separatedBy: " -->").first?
                                        .trimmingCharacters(in: .whitespaces) ?? e.course)
                                    .font(.system(size: 14, weight: .medium)).foregroundStyle(pal.ink)
                                    .lineLimit(1)
                                Spacer()
                                Text(e.state).font(.system(size: 11)).foregroundStyle(pal.ok)
                            }
                            Text(e.timePlace)
                                .font(.system(size: 12)).foregroundStyle(pal.inkSub)
                                .lineLimit(2)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 10)
                        .contentShape(Rectangle())
                    }
                    .pressable()
                }
            }
        }
    }
}

/// 未完成待办：没签的签到（type 0 未签，signStatus 2 已结束的不算）
private struct TodoCard: View {
    @ObservedObject var vm: AppViewModel
    @Environment(\.pal) private var pal

    private static let hm: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm"
        return f
    }()

    private func deadline(_ s: SignItem) -> String {
        guard s.end > 0 else { return "" }
        return "截止 " + TodoCard.hm.string(from: Date(timeIntervalSince1970: TimeInterval(s.end) / 1000))
    }

    var body: some View {
        let todo = (vm.signs.value ?? []).filter { $0.type == 0 && $0.signStatus != 2 }
        if !todo.isEmpty {
            SectionCard {
                HStack {
                    Text("待办").font(.system(size: 15, weight: .medium)).foregroundStyle(pal.ink)
                    Spacer()
                    Text("\(todo.count) 项未完成").font(.system(size: 12)).foregroundStyle(pal.inkFaint)
                }
                Spacer().frame(height: 6)
                ForEach(Array(todo.prefix(3).enumerated()), id: \.offset) { i, s in
                    if i > 0 { ThinDivider() }
                    NavigationLink(value: HomeScreen.Sub.sign) {
                        HStack(spacing: 10) {
                            Image(systemName: "checklist")
                                .font(.system(size: 14))
                                .foregroundStyle(pal.accent)
                                .frame(width: 28, height: 28)
                                .background(pal.accentSoft)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(s.signTitle.isEmpty ? "签到" : s.signTitle)
                                    .font(.system(size: 14)).foregroundStyle(pal.ink)
                                    .lineLimit(1)
                                Text(deadline(s))
                                    .font(.system(size: 12)).foregroundStyle(pal.inkFaint)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .semibold)).foregroundStyle(pal.inkFaint)
                        }
                        .padding(.vertical, 10)
                        .contentShape(Rectangle())
                    }
                    .pressable()
                }
            }
        }
    }
}

struct CourseRow: View {
    let c: PortalCourse
    let unitTimes: [String]
    @Environment(\.pal) private var pal

    var body: some View {
        let time = c.startUnit - 1 < unitTimes.count ? unitTimes[c.startUnit - 1] : ""
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(c.startUnit)-\(c.endUnit) 节")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(pal.accent)
                if !time.isEmpty {
                    Text(time).font(.system(size: 12)).foregroundStyle(pal.inkFaint)
                }
            }
            .frame(width: 56, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(c.name).font(.system(size: 15)).foregroundStyle(pal.ink)
                Text([c.place, c.teacher].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.system(size: 12)).foregroundStyle(pal.inkSub)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
