import SwiftUI

private enum CampusTab: Int, CaseIterable {
    case home, timetable, pay, spending
    var title: String { ["首页","课表","付款码","消费"][rawValue] }
    var symbol: String { ["house.fill","calendar","qrcode","chart.bar.fill"][rawValue] }
}

struct HomeScreen: View {
    @ObservedObject var vm: AppViewModel
    @Environment(\.pal) private var pal
    @Environment(\.scenePhase) private var phase
    @State private var tab = CampusTab.home
    @State private var payRoot = UUID()
    @State private var scheduleRoot = UUID()
    @State private var spendingPath = NavigationPath()
    @State private var path = NavigationPath()
    @ObservedObject private var stage = StageBus.shared

    enum Sub: String, Identifiable, Hashable {
        case bath, academic, timetable, grades, exams, wz, dorm, net, sign, leave, log, yearly, pay, profile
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
        Entry(sub: .sign, label: "签到", hint: "定位 · 签到记录", icon: "location.fill"),
        Entry(sub: .bath, label: "浴室", hint: "用水码 · 用水统计", icon: "shower"),
        Entry(sub: .academic, label: "教务", hint: "课表 · 成绩 · 考试", icon: "graduationcap"),
        Entry(sub: .wz, label: "学工", hint: "签到 · 请假", icon: "list.bullet.clipboard"),
        Entry(sub: .dorm, label: "宿舍", hint: "电费 · 室友", icon: "bed.double"),
        Entry(sub: .net, label: "校园网", hint: "设备 · 流量", icon: "antenna.radiowaves.left.and.right"),
    ]

    var body: some View {
        TabView(selection: $tab) {
            ForEach(CampusTab.allCases, id: \.self) { item in
                destination(item)
                    .tabItem { Label(item.title, systemImage: item.symbol) }
                    .tag(item)
            }
        }
        .onChange(of: vm.widgetRoute, initial: true) { _, route in
            guard let route else { return }
            switch route {
            case .schedule: scheduleRoot = UUID(); tab = .timetable
            case .pay: payRoot = UUID(); tab = .pay
            case .spending: spendingPath = NavigationPath(); tab = .spending
            case .sign, .exams:
                path = NavigationPath([route == .sign ? Sub.sign : Sub.exams])
                tab = .home
            }
            vm.widgetRoute = nil
        }
        .task(id: phase) {
            guard phase == .active else { return }
            while !Task.isCancelled {
                await vm.onForeground()
                await vm.waitForPaymentPreparation()
                guard !Task.isCancelled else { return }
                await vm.refreshExams()
                let now = Date()
                let midnight = CampusDate.addingDays(1, to: CampusDate.calendar.startOfDay(for: now))
                do { try await Task.sleep(for: .seconds(max(1, midnight.timeIntervalSince(now)))) }
                catch { return }
            }
        }
    }

    private var payment: some View {
        PayScreen(vm: vm, onSpending: {
            spendingPath = NavigationPath()
            tab = .spending
        })
    }

    @ViewBuilder private func destination(_ item: CampusTab) -> some View {
        switch item {
        case .home: dashboard
        case .timetable: NavigationStack { TimetableView(vm: vm) }.id(scheduleRoot)
        case .pay: NavigationStack { payment }.id(payRoot)
        case .spending: NavigationStack(path: $spendingPath) { TradeStatsScreen(vm: vm) }
        }
    }

    // 标题使用整行剩余宽度，避免被工具栏按单个图标的宽度裁切。
    private var dashboardHeader: some View {
        HStack(spacing: 10) {
            Text("FastXPU")
                .font(.title.bold())
                .lineLimit(1)
                .minimumScaleFactor(0.55)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
            if #available(iOS 26, *) {
                headerActions.glassEffect(.regular, in: Capsule())
            } else {
                headerActions.background(.regularMaterial, in: Capsule())
            }
        }
        .frame(maxWidth: 680)
        .padding(.horizontal, 18)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .background(pal.bg)
    }

    private var headerActions: some View {
        HStack(spacing: 6) {
            NavigationLink(value: Sub.profile) {
                Label("设置", systemImage: "gearshape").frame(width: 44, height: 44).contentShape(Rectangle())
            }
            NavigationLink(value: Sub.pay) {
                Label("付款码", systemImage: "qrcode").frame(width: 44, height: 44).contentShape(Rectangle())
            }
        }
        .labelStyle(.iconOnly)
        .font(.title3.weight(.semibold))
        .foregroundStyle(pal.accent)
        .padding(.horizontal, 6)
        .fixedSize()
        .pressable()
    }

    private var dashboard: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    TodayTimetable(vm: vm)
                    Text("校园服务").font(.title3.bold()).padding(.leading, 4)
                    FunctionList()
                    TodoCard(vm: vm)
                    ExamTodoCard(vm: vm)
                    if vm.preloading { PreloadBar(vm: vm, stage: stage.text) }
                }
                .screenContent()
            }
            .background(pal.bg.ignoresSafeArea())
            .safeAreaInset(edge: .top, spacing: 0) { dashboardHeader }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: Sub.self) { subView($0) }
            .navigationDestination(for: SignRoute.self) { SignDetailView(vm: vm, route: $0) }
            .task {
                await vm.waitForPaymentPreparation()
                if Task.isCancelled { return }
                // 只在还没加载过时才拉：从二级页返回时不重新 loading，卡片不会闪一下
                if case .idle = vm.signs { vm.loadSigns() }
            }
        }
    }

    @ViewBuilder
    private func subView(_ s: Sub) -> some View {
        switch s {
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
        case .pay:
            payment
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
    @Environment(\.dynamicTypeSize) private var size
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: size.isAccessibilitySize ? 240 : 144), spacing: 12)], spacing: 12) {
            ForEach(HomeScreen.entries) { entry in
                NavigationLink(value: entry.sub) {
                    SectionCard(padding: 15) {
                        HStack {
                            ServiceIcon(symbol: entry.icon)
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
                        }
                        Text(entry.label).font(.headline).padding(.top, 10)
                        Text(entry.hint).font(.caption).foregroundStyle(.secondary).padding(.top, 3).lineLimit(2, reservesSpace: true)
                    }.foregroundStyle(.primary).contentShape(Rectangle())
                }.pressable()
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
                    ServiceIcon(symbol: "calendar")
                    Text("今日课表").font(.title3.bold()).foregroundStyle(pal.ink)
                    Spacer()
                    Text("\(pw.weekName) · \(CampusDate.short(.now))")
                        .font(.footnote).foregroundStyle(pal.inkFaint)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold)).foregroundStyle(pal.inkFaint)
                }
                Spacer().frame(height: 8)
                if todays.isEmpty {
                    Text("今天没有课程，查看本周安排").font(.subheadline).foregroundStyle(pal.accent)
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
                    SectionCard { content }.foregroundStyle(pal.ink)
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

/// 缓存也按北京时间过滤，学校状态延迟时仍能移除过期考试。
private struct ExamTodoCard: View {
    @ObservedObject var vm: AppViewModel
    @Environment(\.pal) private var pal

    var body: some View {
        TimelineView(.everyMinute) { context in
            content(at: context.date)
        }
    }

    @ViewBuilder private func content(at now: Date) -> some View {
        let pending = (vm.exams.value ?? []).filter {
            ExamWindow.pending(state: $0.state, window: $0.window, at: now)
        }.sorted { ($0.window?.start ?? $0.window?.day ?? .distantFuture) < ($1.window?.start ?? $1.window?.day ?? .distantFuture) }
        if !pending.isEmpty {
            SectionCard {
                NavigationLink(value: HomeScreen.Sub.exams) {
                    HStack {
                        Text("待考科目").font(.headline).foregroundStyle(.primary)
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
            .frame(width: 62, alignment: .leading)
            Capsule().fill(pal.accent).frame(width: 3, height: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(c.name).font(.headline).foregroundStyle(pal.ink)
                Text([c.place, c.teacher].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.footnote).foregroundStyle(pal.inkSub)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
