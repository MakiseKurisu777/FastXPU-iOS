import SwiftUI

/// 主页：功能入口 → 今天的课表 → 未考考试 → 未完成待办。
/// 走系统 NavigationStack：系统返回按钮、左缘侧滑返回、转场动画都由系统提供。
struct HomeScreen: View {
    @ObservedObject var vm: AppViewModel
    @Environment(\.pal) private var pal
    @State private var path = NavigationPath()
    @ObservedObject private var stage = StageBus.shared

    enum Sub: String, Identifiable, Hashable {
        case pay, bath, academic, timetable, grades, exams, wz, dorm, net, sign, leave, log, yearly, recharge, profile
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
        Entry(sub: .bath, label: "浴室", hint: "用水码 · 用水统计", icon: "shower"),
        Entry(sub: .academic, label: "教务", hint: "课表 · 成绩 · 考试", icon: "graduationcap"),
        Entry(sub: .wz, label: "学工", hint: "签到 · 请假", icon: "list.bullet.clipboard"),
        Entry(sub: .dorm, label: "宿舍", hint: "电费 · 室友", icon: "bed.double"),
        Entry(sub: .net, label: "校园网", hint: "设备 · 流量", icon: "antenna.radiowaves.left.and.right"),
    ]

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(spacing: 12) {
                    paymentLink
                    FunctionList()
                    TodayTimetable(vm: vm)
                    ExamTodoCard(vm: vm)
                    TodoCard(vm: vm)
                    if vm.preloading { PreloadBar(vm: vm, stage: stage.text) }
                }
                .screenContent()
            }
            .background(pal.bg.ignoresSafeArea())
            .navigationTitle("Fast XPU")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink(value: Sub.log) {
                        Label("日志", systemImage: "doc.text.magnifyingglass")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink(value: Sub.profile) {
                        Label("我的", systemImage: "person.crop.circle")
                    }
                }
            }
            .navigationDestination(for: Sub.self) { subView($0) }
            .navigationDestination(for: SignRoute.self) { SignDetailView(vm: vm, route: $0) }
            .task {
                await vm.waitForPaymentPreparation()
                if Task.isCancelled { return }
                // 只在还没加载过时才拉：从二级页返回时不重新 loading，卡片不会闪一下
                if case .idle = vm.exams { vm.loadExams() }
                if case .idle = vm.signs { vm.loadSigns() }
            }
        }
    }

    private var paymentLink: some View {
        NavigationLink(value: Sub.pay) {
            HStack(spacing: 14) {
                Image(systemName: "qrcode")
                    .font(.title2.weight(.semibold))
                    .frame(width: 50, height: 50)
                    .background(pal.onAccent.opacity(0.15), in: RoundedRectangle(cornerRadius: Shape.m))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("付款码").font(.title3.weight(.semibold))
                    Text("余额与充值 · 消费统计").font(.footnote)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .accessibilityHidden(true)
            }
            .foregroundStyle(pal.onAccent)
            .padding(16)
            .background(pal.accent, in: RoundedRectangle(cornerRadius: Shape.l))
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(PressableStyle())
    }

    @ViewBuilder
    private func subView(_ s: Sub) -> some View {
        switch s {
        case .pay:
            PayScreen(vm: vm) {
                vm.openOfficialRecharge()
                path.append(Sub.recharge)
            }
        case .bath:
            BathScreen(vm: vm)
        case .academic:
            AcademicScreen()
        case .timetable:
            TimetableView(vm: vm)
        case .grades:
            GradeView(vm: vm)
        case .exams:
            ExamView(vm: vm)
        case .wz:
            StudentAffairsScreen(vm: vm, onSign: { path.append(Sub.sign) },
                                 onLeave: { path.append(Sub.leave) },
                                 onYearly: { vm.openYearly(); path.append(Sub.yearly) })
        case .dorm:
            DormView(vm: vm)
        case .net:
            NetView(vm: vm)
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
            Text(stage).font(.footnote).foregroundStyle(pal.inkSub)
        }
        .padding(.vertical, 8)
    }
}

private struct FunctionList: View {
    @Environment(\.pal) private var pal

    var body: some View {
        SectionCard(padding: 0) {
            ForEach(HomeScreen.entries) { entry in
                if entry.id != HomeScreen.entries.first?.id {
                    Divider().padding(.leading, 48)
                }
                NavigationLink(value: entry.sub) {
                    HStack(spacing: 12) {
                        Image(systemName: entry.icon)
                            .foregroundStyle(pal.accent)
                            .frame(width: 22)
                            .accessibilityHidden(true)
                        ViewThatFits(in: .horizontal) {
                            HStack {
                                Text(entry.label).fixedSize()
                                Spacer(minLength: 8)
                                Text(entry.hint).fixedSize().font(.footnote).foregroundStyle(.secondary)
                            }
                            VStack(alignment: .leading, spacing: 3) {
                                Text(entry.label)
                                Text(entry.hint).font(.footnote).foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                    .accessibilityElement(children: .combine)
                }
                .pressable()
            }
        }
    }
}

/// 今天的课：先读缓存秒开，再后台对账
private struct TodayTimetable: View {
    @ObservedObject var vm: AppViewModel
    @Environment(\.pal) private var pal

    private var content: some View {
        Group {
            switch vm.timetable {
            case .ok(let pw):
                let todays = pw.courses
                    .filter { $0.weekday == CampusDate.weekdayIndex(.now) }
                    .sorted { $0.startUnit < $1.startUnit }
                HStack {
                    Text("今日课表").font(.headline).foregroundStyle(pal.ink)
                    Spacer()
                    Text("\(pw.weekName) · \(CampusDate.short(.now))")
                        .font(.footnote).foregroundStyle(pal.inkFaint)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold)).foregroundStyle(pal.inkFaint)
                }
                Spacer().frame(height: 8)
                if todays.isEmpty {
                    Text("今天没课").font(.subheadline).foregroundStyle(pal.inkSub)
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
                Text("正在加载课表…").font(.subheadline.weight(.medium)).foregroundStyle(pal.ink)
                Spacer().frame(height: 8)
                ProgressView().tint(pal.accent)
            case .err(let m):
                Text("课表加载失败").font(.subheadline.weight(.medium)).foregroundStyle(pal.ink)
                Spacer().frame(height: 4)
                Text(m).font(.footnote).foregroundStyle(pal.inkSub)
                Spacer().frame(height: 12)
                GhostButton("重试") { vm.loadTimetable() }
            }
        }
    }

    var body: some View {
        Group {
            if case .ok = vm.timetable {
                // 课表已加载：整块可点，进课表详情
                NavigationLink(value: HomeScreen.Sub.timetable) {
                    SectionCard { content }
                }
                .pressable()
            } else {
                SectionCard { content }
            }
        }
        .onAppear {
            let monday = CampusDate.key(CampusDate.monday(containing: .now))
            if !vm.timetable.isLoading, vm.timetable.value?.startDate != monday {
                vm.loadTimetable()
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
                NavigationLink(value: HomeScreen.Sub.exams) {
                    HStack {
                        Text("未考考试").font(.headline).foregroundStyle(.primary)
                        Spacer()
                        Text("\(pending.count) 场").font(.footnote).foregroundStyle(.secondary)
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary).accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                .pressable()
                Spacer().frame(height: 6)
                ForEach(Array(pending.prefix(3).enumerated()), id: \.offset) { i, e in
                    if i > 0 { ThinDivider() }
                    NavigationLink {
                        ExamDetailView(exam: e)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(e.displayCourse)
                                    .font(.subheadline.weight(.medium)).foregroundStyle(pal.ink)
                                    .lineLimit(1)
                                Spacer()
                                Text(e.state).font(.system(size: 11)).foregroundStyle(pal.ok)
                            }
                            Text(e.timePlace)
                                .font(.footnote).foregroundStyle(pal.inkSub)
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
        f.timeZone = CampusDate.timeZone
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
                    Text("待办").font(.subheadline.weight(.medium)).foregroundStyle(pal.ink)
                    Spacer()
                    Text("\(todo.count) 项未完成").font(.footnote).foregroundStyle(pal.inkFaint)
                }
                Spacer().frame(height: 6)
                ForEach(Array(todo.prefix(3).enumerated()), id: \.offset) { i, s in
                    if i > 0 { ThinDivider() }
                    NavigationLink(value: SignRoute(id: s.id, schoolId: s.schoolId, signId: s.signId)) {
                        HStack(spacing: 10) {
                            Image(systemName: "checklist")
                                .font(.subheadline)
                                .foregroundStyle(pal.accent)
                                .frame(width: 28, height: 28)
                                .background(pal.accentSoft)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(s.signTitle.isEmpty ? "签到" : s.signTitle)
                                    .font(.subheadline).foregroundStyle(pal.ink)
                                    .lineLimit(1)
                                Text(deadline(s))
                                    .font(.footnote).foregroundStyle(pal.inkFaint)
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
        let time = unitTimes.indices.contains(c.startUnit - 1) ? unitTimes[c.startUnit - 1] : ""
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(c.startUnit)-\(c.endUnit) 节")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(pal.accent)
                if !time.isEmpty {
                    Text(time).font(.footnote).foregroundStyle(pal.inkFaint)
                }
            }
            .frame(width: 56, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(c.name).font(.subheadline).foregroundStyle(pal.ink)
                Text([c.place, c.teacher].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.footnote).foregroundStyle(pal.inkSub)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
