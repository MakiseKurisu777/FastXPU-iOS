import SwiftUI

private let dtFull: DateFormatter = {
    let f = DateFormatter()
    f.dateFormat = "yyyy-MM-dd HH:mm:00"
    return f
}()

private let dtShow: DateFormatter = {
    let f = DateFormatter()
    f.dateFormat = "yyyy-MM-dd HH:mm"
    return f
}()

/// 0 未提交 / 10 待审核 / 20 待开始 / 30 未通过 / 40 进行中 / 41 已逾期 / 50 已销假 / 60 已撤回 / 61 已退回
private func leaveStatus(_ s: Int) -> String {
    switch s {
    case 0: return "未提交"
    case 10: return "待审核"
    case 20: return "待开始"
    case 30: return "未通过"
    case 40: return "进行中"
    case 41: return "已逾期"
    case 50: return "已销假"
    case 60: return "已撤回"
    case 61: return "已退回"
    default: return "状态 \(s)"
    }
}

private func leaveStatusColor(_ s: Int, _ pal: Palette) -> Color {
    switch s {
    case 10, 20: return pal.warn
    case 30, 41, 61: return pal.bad
    case 40: return pal.accent
    case 50: return pal.ok
    default: return pal.inkFaint
    }
}

// 官方列表页的按钮条件
private func canProof(_ s: Int) -> Bool { s == 40 || s == 41 }
private func canDelay(_ s: Int) -> Bool { s == 40 }
private func canTerminate(_ s: Int) -> Bool { s == 20 || s == 40 || s == 41 }
private func canRevoke(_ s: Int) -> Bool { s == 10 }
private func canDelete(_ s: Int) -> Bool { s == 0 || s == 61 }
private func canPdf(_ s: Int) -> Bool { s == 20 || s == 40 || s == 41 || s == 50 }

/// 点是否在多边形内（射线法）。pts 是 [(lng, lat)]
private func inPolygon(lat: Double, lng: Double, pts: [(Double, Double)]) -> Bool {
    var inside = false
    var j = pts.count - 1
    for i in pts.indices {
        let (xi, yi) = pts[i]
        let (xj, yj) = pts[j]
        if (yi > lat) != (yj > lat) && lng < (xj - xi) * (lat - yi) / (yj - yi) + xi {
            inside.toggle()
        }
        j = i
    }
    return inside
}

private func parsePolygon(_ json: String) -> [(Double, Double)]? {
    guard let j = JO.parse(json), j.raw is [Any] else { return nil }
    var out: [(Double, Double)] = []
    for p in j.list {
        guard p.raw is [Any], p.count >= 2 else { return nil }
        out.append((p[0].asDouble, p[1].asDouble))
    }
    return out
}

/// JSON 字符串字面量（带引号），服务端 leaveLocation 要的就是这个形态
private func jsonQuote(_ s: String) -> String {
    guard let d = try? JSONSerialization.data(withJSONObject: [s]),
          let str = String(data: d, encoding: .utf8), str.count >= 2 else { return "\"\"" }
    return String(str.dropFirst().dropLast())
}

private func actionKey(_ a: Ui<String>) -> String {
    switch a {
    case .idle: return "idle"
    case .loading: return "loading"
    case .ok(let s): return "ok:" + s
    case .err(let m): return "err:" + m
    }
}

/// 请假页内路由：详情 / 凭证 / 申请 / 延期，全部走系统 push（返回按钮 + 侧滑返回）
enum LeaveRoute: Hashable {
    case detail(String)
    case proof(String)
    case apply
    case delay(String)
}

struct LeaveScreen: View {
    @ObservedObject var vm: AppViewModel

    var body: some View {
        LeaveListView(vm: vm)
    }
}

// MARK: - 列表

private struct LeaveListView: View {
    @ObservedObject var vm: AppViewModel
    @Environment(\.pal) private var pal

    var body: some View {
        Group {
            switch vm.leaves {
            case .ok(let list):
                if list.isEmpty {
                    EmptyBox(text: "还没有请假记录")
                } else {
                    ScrollView {
                        VStack(spacing: 12) {
                            ForEach(list, id: \.id) { l in
                                NavigationLink(value: LeaveRoute.detail(l.id)) { LeaveCard(l: l) }
                                    .buttonStyle(PressableStyle())
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.bottom, 20)
                    }
                    .refreshable { vm.loadLeaves() }
                }
            case .idle, .loading:
                Loading()
            case .err(let m):
                ErrorBox(message: m) { vm.loadLeaves() }
            }
        }
        .background(pal.bg.ignoresSafeArea())
        .navigationTitle("请假")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink(value: LeaveRoute.apply) { Text("申请") }
            }
        }
        .onAppear { vm.loadLeaves() }
        // destination 必须和发出 NavigationLink 的视图在同一层，toolbar 里的「申请」才认
        .navigationDestination(for: LeaveRoute.self) { r in
            switch r {
            case .detail(let id): LeaveDetailView(vm: vm, id: id)
            case .proof(let id): LeaveProofView(vm: vm, id: id)
            case .apply: LeaveApplyView(vm: vm)
            case .delay(let id): LeaveDelayView(vm: vm, id: id)
            }
        }
    }
}

private struct LeaveCard: View {
    let l: Leave
    @Environment(\.pal) private var pal

    var body: some View {
        SectionCard {
            HStack {
                Text(l.leaveType)
                    .font(.system(size: 16, weight: .medium)).foregroundStyle(pal.ink)
                Spacer()
                Text(leaveStatus(l.status))
                    .font(.system(size: 12)).foregroundStyle(leaveStatusColor(l.status, pal))
            }
            Spacer().frame(height: 8)
            Row2(label: "开始", value: l.beginTime)
            Row2(label: "结束", value: l.finalTime)
            if !l.destination.isEmpty { Row2(label: "去向", value: l.destination) }
            if !l.reason.isEmpty { Row2(label: "事由", value: l.reason) }
        }
    }
}

// MARK: - 详情

private struct LeaveDetailView: View {
    @ObservedObject var vm: AppViewModel
    let id: String
    @Environment(\.pal) private var pal
    @Environment(\.dismiss) private var dismiss
    @State private var terminating = false

    var body: some View {
        VStack(spacing: 0) {
            switch vm.leaveDetail {
            case .ok(let lv):
                ScrollView {
                    VStack(spacing: 12) {
                        SectionCard {
                            HStack {
                                Text(lv.leaveType)
                                    .font(.system(size: 18, weight: .medium)).foregroundStyle(pal.ink)
                                Spacer()
                                Text(leaveStatus(lv.status))
                                    .font(.system(size: 13))
                                    .foregroundStyle(leaveStatusColor(lv.status, pal))
                            }
                            Spacer().frame(height: 8)
                            Row2(label: "开始", value: lv.beginTime)
                            Row2(label: "结束", value: lv.endTime)
                            Row2(label: "是否出校", value: lv.isOutSchool == 1 ? "是" : "否")
                            if !lv.destination.isEmpty { Row2(label: "去向", value: lv.destination) }
                            Row2(label: "事由", value: lv.reason.isEmpty ? "-" : lv.reason)
                            Row2(label: "紧急联系", value: lv.emergencyContact.isEmpty ? "-" : lv.emergencyContact)
                            Row2(label: "提交时间", value: lv.submitTime.isEmpty ? "-" : lv.submitTime)
                            Row2(label: "请假位置", value: lv.leaveLocation.isEmpty ? "-" : lv.leaveLocation)
                            if !lv.accessory.isEmpty { Row2(label: "附件", value: "\(lv.accessory.count) 个") }
                        }

                        SectionCard {
                            CardTitle(text: "学生信息")
                            Spacer().frame(height: 6)
                            Row2(label: "姓名", value: lv.name)
                            Row2(label: "学号", value: lv.number)
                            Row2(label: "学院", value: lv.college)
                            Row2(label: "班级", value: lv.classesName)
                            Row2(label: "宿舍",
                                 value: "\(lv.location) \(lv.dorm)".trimmingCharacters(in: .whitespaces))
                        }

                        ApproveCard(list: lv.approves, teacherName: lv.teacherName, teacherPhone: lv.teacherPhone)
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 20)
                }
                .frame(maxHeight: .infinity)

                VStack(alignment: .leading, spacing: 8) {
                    switch vm.action {
                    case .err(let m): Text(m).font(.system(size: 13)).foregroundStyle(pal.bad)
                    case .loading: Text("提交中…").font(.system(size: 13)).foregroundStyle(pal.inkSub)
                    default: EmptyView()
                    }
                    switch vm.pdf {
                    case .ok(let p):
                        Text("假条已发到邮箱").font(.system(size: 13)).foregroundStyle(pal.ok)
                        Text("文件 \(p.0)").font(.system(size: 12)).foregroundStyle(pal.inkSub)
                        if !p.1.isEmpty {
                            Text("解压密码 \(p.1)").font(.system(size: 12)).foregroundStyle(pal.inkSub)
                        }
                    case .err(let m): Text(m).font(.system(size: 13)).foregroundStyle(pal.bad)
                    case .loading: Text("正在发假条…").font(.system(size: 13)).foregroundStyle(pal.inkSub)
                    case .idle: EmptyView()
                    }

                    if canTerminate(lv.status) {
                        PrimaryButton(terminating ? "定位中…" : "销假", enabled: !terminating) {
                            if GeoFetcher.shared.hasPermission() {
                                if vm.leaveArea.value != nil { terminating = true } else { vm.loadLeaveArea() }
                            } else {
                                Task { @MainActor in
                                    await GeoFetcher.shared.requestPermission()
                                    if GeoFetcher.shared.hasPermission() {
                                        if vm.leaveArea.value != nil { terminating = true } else { vm.loadLeaveArea() }
                                    }
                                }
                            }
                        }
                    }
                    if canProof(lv.status) {
                        NavigationLink(value: LeaveRoute.proof(id)) {
                            Text("查看凭证")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(pal.ink)
                                .frame(maxWidth: .infinity)
                                .frame(height: 48)
                                .overlay(RoundedRectangle(cornerRadius: Shape.s).stroke(pal.divider, lineWidth: 1))
                        }
                        .buttonStyle(PressableStyle())
                    }
                    if canPdf(lv.status) {
                        GhostButton("假条发到邮箱") { vm.sendLeavePdf(id: id) }
                    }
                    if canDelay(lv.status) {
                        NavigationLink(value: LeaveRoute.delay(id)) {
                            Text("延期")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(pal.ink)
                                .frame(maxWidth: .infinity)
                                .frame(height: 48)
                                .overlay(RoundedRectangle(cornerRadius: Shape.s).stroke(pal.divider, lineWidth: 1))
                        }
                        .buttonStyle(PressableStyle())
                    }
                    if canRevoke(lv.status) && lv.leaveType != "集体请假" {
                        GhostButton("撤回") { vm.revokeLeave(id: id) }
                    }
                    if canDelete(lv.status) {
                        GhostButton("删除") { vm.deleteLeave(id: id) }
                    }
                }
                .padding(16)
            case .idle, .loading:
                Loading()
            case .err(let m):
                ErrorBox(message: m) { vm.loadLeaveDetail(id: id) }
            }
        }
        .background(pal.bg.ignoresSafeArea())
        .navigationTitle("请假详情")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { vm.loadLeaveDetail(id: id) }
        .onChange(of: terminating) { _, t in
            if t { Task { @MainActor in await doTerminate() } }
        }
        .onChange(of: actionKey(vm.action)) { _, k in
            if k.hasPrefix("ok:") {
                vm.clearAction()
                vm.loadLeaves()
                dismiss()
            }
        }
    }

    /// 销假：官方流程是 getArea 拿围栏 -> 地图组件定位 -> terminateLeaves{id, terminateGPS: 围栏 JSON}
    @MainActor
    private func doTerminate() async {
        guard let a = vm.leaveArea.value else {
            vm.loadLeaveArea()
            terminating = false
            return
        }
        do {
            let f = try await Geo.fix()
            let inside: Bool
            if a.shape == 1 {
                let pts = parsePolygon(a.polygonJson)
                inside = pts != nil && inPolygon(lat: f.latitude, lng: f.longitude, pts: pts!)
            } else {
                inside = Geo.distanceMeters(f.latitude, f.longitude, a.latitude, a.longitude) <= Double(a.radius)
            }
            if inside { vm.terminateLeave(id: id, areaJson: a.raw) } else { vm.clearAction() }
        } catch {
            vm.clearAction()
        }
        terminating = false
    }
}

private struct ApproveCard: View {
    let list: [LeaveApprove]
    let teacherName: String
    let teacherPhone: String
    @Environment(\.pal) private var pal

    var body: some View {
        SectionCard {
            CardTitle(text: "审批流程")
            Spacer().frame(height: 6)
            if list.isEmpty {
                Row2(label: "审批人", value: teacherName.isEmpty ? "-" : teacherName)
                if !teacherPhone.isEmpty { Row2(label: "联系电话", value: teacherPhone) }
            } else {
                ForEach(Array(list.enumerated()), id: \.offset) { i, a in
                    if i > 0 { ThinDivider() }
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 8) {
                            Text(a.name).font(.system(size: 14)).foregroundStyle(pal.ink)
                            Text(a.userType).font(.system(size: 11)).foregroundStyle(pal.inkFaint)
                            Spacer()
                            Text(a.isPass == 20 ? "已通过" : (a.isPass == 61 ? "已退回" : (a.isPass == 10 ? "待审核" : "")))
                                .font(.system(size: 12))
                                .foregroundStyle(a.isPass == 20 ? pal.ok : (a.isPass == 61 ? pal.bad : pal.warn))
                        }
                        if !a.createTime.isEmpty {
                            Text(a.createTime).font(.system(size: 12)).foregroundStyle(pal.inkFaint)
                        }
                        if !a.context.isEmpty {
                            Text(a.context).font(.system(size: 12)).foregroundStyle(pal.inkSub)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 8)
                }
            }
        }
    }
}

// MARK: - 凭证

private struct LeaveProofView: View {
    @ObservedObject var vm: AppViewModel
    let id: String
    @Environment(\.pal) private var pal

    var body: some View {
        VStack(spacing: 0) {
            switch vm.leaveProof {
            case .ok(let d):
                ScrollView {
                    VStack(spacing: 12) {
                        SectionCard(padding: 20) {
                            Text("西安工程大学学生请假凭证")
                                .font(.system(size: 15, weight: .medium)).foregroundStyle(pal.ink)
                            Spacer().frame(height: 14)
                            if !d.qrcode.isEmpty {
                                QrView(content: d.qrcode)
                                    .frame(width: 230, height: 230)
                                    .frame(maxWidth: .infinity)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                Spacer().frame(height: 10)
                                Text("每 50 秒自动刷新")
                                    .font(.system(size: 12)).foregroundStyle(pal.inkFaint)
                                    .frame(maxWidth: .infinity)
                            } else {
                                EmptyBox(text: "当前没有有效凭证")
                            }
                        }

                        SectionCard {
                            CardTitle(text: "凭证信息")
                            Spacer().frame(height: 6)
                            Row2(label: "姓名", value: d.name)
                            Row2(label: "学号", value: d.number)
                            Row2(label: "学院", value: d.college)
                            Row2(label: "年级", value: d.grade)
                            Row2(label: "校区", value: d.area)
                            Row2(label: "类型", value: d.type)
                            Row2(label: "开始", value: d.start)
                            Row2(label: "结束", value: d.end)
                            Row2(label: "审批人", value: d.teacher)
                            Row2(label: "紧急联系", value: d.emergency)
                            if d.isOutSchool == 1 { Row2(label: "出校地点", value: d.outSchoolLocation) }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 20)
                }
            case .idle, .loading:
                Loading()
            case .err(let m):
                ErrorBox(message: m) { vm.loadLeaveProof(id: id) }
            }
        }
        .background(pal.bg.ignoresSafeArea())
        .navigationTitle("请假凭证")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { vm.loadLeaveProof(id: id) }
        .task {
            // 官方每 50 秒换一次二维码
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 50_000_000_000)
                if Task.isCancelled { break }
                await MainActor.run { vm.loadLeaveProof(id: id) }
            }
        }
    }
}

// MARK: - 日期选择

private struct DatePickSheet: View {
    let initial: Date
    let onPick: (Date) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var date: Date

    init(initial: Date, onPick: @escaping (Date) -> Void) {
        self.initial = initial
        self.onPick = onPick
        _date = State(initialValue: initial)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button("取消") { dismiss() }
                Spacer()
                Button("确定") {
                    onPick(date)
                    dismiss()
                }
            }
            .padding()
            DatePicker("", selection: $date, displayedComponents: [.date])
                .datePickerStyle(.graphical)
                .labelsHidden()
            Spacer()
        }
        .presentationDetents([.medium])
    }
}

/// 只换年月日，保留原来的时分（对齐 Android：点时间只改日期，小时固定）
private func withDay(_ picked: Date, keep: Date) -> Date {
    let c = Calendar.current
    var out = c.dateComponents([.year, .month, .day], from: picked)
    let t = c.dateComponents([.hour, .minute], from: keep)
    out.hour = t.hour
    out.minute = t.minute
    out.second = 0
    return c.date(from: out) ?? picked
}

private func roundToHour(_ d: Date) -> Date {
    let c = Calendar.current
    var dc = c.dateComponents([.year, .month, .day, .hour], from: d)
    dc.minute = 0
    dc.second = 0
    return c.date(from: dc) ?? d
}

private func atHour(_ d: Date, _ h: Int) -> Date {
    let c = Calendar.current
    var dc = c.dateComponents([.year, .month, .day], from: d)
    dc.hour = h
    dc.minute = 0
    dc.second = 0
    return c.date(from: dc) ?? d
}

// MARK: - 申请

private struct LeaveApplyView: View {
    @ObservedObject var vm: AppViewModel
    @Environment(\.pal) private var pal
    @Environment(\.dismiss) private var dismiss

    @State private var typeId = ""
    @State private var typeName = ""
    @State private var start = roundToHour(Date().addingTimeInterval(3600))
    @State private var end = atHour(Date().addingTimeInterval(86400), 18)
    @State private var isOut = false
    @State private var province = ""
    @State private var city = ""
    @State private var street = ""
    @State private var reason = ""
    @State private var contact = ""
    @State private var location = ""
    @State private var picking: Int? = nil   // 1 开始 / 2 结束

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 12) {
                    SectionCard {
                        CardTitle(text: "请假类型")
                        Spacer().frame(height: 8)
                        switch vm.leaveTypes {
                        case .ok(let list):
                            ForEach(list, id: \.id) { ty in
                                TypeRow(t: ty, selected: ty.id == typeId) {
                                    typeId = ty.id
                                    typeName = ty.name
                                }
                            }
                        case .idle, .loading:
                            Loading().frame(height: 80)
                        case .err(let m):
                            Text(m).font(.system(size: 13)).foregroundStyle(pal.bad)
                        }
                    }

                    SectionCard {
                        CardTitle(text: "起止时间")
                        Spacer().frame(height: 8)
                        Row2(label: "开始", value: dtShow.string(from: start)) { picking = 1 }
                        Row2(label: "结束", value: dtShow.string(from: end)) { picking = 2 }
                        Spacer().frame(height: 4)
                        Text("点时间可改日期，小时固定；需要更细的时间到官方 App 里调")
                            .font(.system(size: 11)).foregroundStyle(pal.inkFaint)
                    }

                    SectionCard {
                        HStack {
                            Text("出校")
                                .font(.system(size: 15, weight: .semibold)).foregroundStyle(pal.ink)
                            Spacer()
                            Toggle("", isOn: $isOut).labelsHidden()
                        }
                        if isOut {
                            Spacer().frame(height: 10)
                            Field(title: "省", text: $province)
                            Spacer().frame(height: 8)
                            Field(title: "市", text: $city)
                            Spacer().frame(height: 8)
                            Field(title: "详细地址", text: $street)
                        }
                    }

                    SectionCard {
                        CardTitle(text: "事由与联系")
                        Spacer().frame(height: 10)
                        Field(title: "请假事由", text: $reason, minHeight: 84)
                        Spacer().frame(height: 8)
                        Field(title: "紧急联系人电话", text: $contact)
                    }

                    SectionCard {
                        CardTitle(text: "审批人")
                        Spacer().frame(height: 6)
                        switch vm.leaveSetting {
                        case .ok(let s):
                            if s.teachers.isEmpty {
                                EmptyBox(text: "选好类型和时间后自动带出")
                            } else {
                                ForEach(Array(s.teachers.enumerated()), id: \.offset) { i, t in
                                    if i > 0 { ThinDivider() }
                                    Row2(label: t.userType.isEmpty ? "审批人" : t.userType, value: t.name)
                                }
                            }
                        case .loading:
                            Text("加载中…").font(.system(size: 13)).foregroundStyle(pal.inkSub)
                        case .err(let m):
                            Text(m).font(.system(size: 13)).foregroundStyle(pal.bad)
                        case .idle:
                            EmptyBox(text: "选好类型后自动带出")
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 20)
            }
            .frame(maxHeight: .infinity)

            VStack(alignment: .leading, spacing: 8) {
                switch vm.action {
                case .err(let m): Text(m).font(.system(size: 13)).foregroundStyle(pal.bad)
                case .loading: Text("提交中…").font(.system(size: 13)).foregroundStyle(pal.inkSub)
                default: EmptyView()
                }
                let ready = !typeId.isEmpty && !reason.isEmpty && !contact.isEmpty
                    && vm.leaveSetting.value != nil && end > start
                PrimaryButton("提交", enabled: ready) { submit(1) }
                GhostButton("存草稿", enabled: ready) { submit(0) }
            }
            .padding(16)
        }
        .background(pal.bg.ignoresSafeArea())
        .navigationTitle("申请请假")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            vm.loadLeaveTypes()
            Task { @MainActor in
                if let f = try? await Geo.fix() { location = f.address }
            }
        }
        .onChange(of: typeId) { _, _ in reloadSetting() }
        .onChange(of: start) { _, _ in reloadSetting() }
        .onChange(of: end) { _, _ in reloadSetting() }
        .onChange(of: isOut) { _, _ in reloadSetting() }
        .onChange(of: actionKey(vm.action)) { _, k in
            if k.hasPrefix("ok:") {
                vm.clearAction()
                vm.loadLeaves()
                dismiss()
            }
        }
        .sheet(item: Binding(get: { picking.map { PickerTag(rawValue: $0) } }, set: { picking = $0?.rawValue })) { tag in
            DatePickSheet(initial: tag.rawValue == 1 ? start : end) { d in
                if tag.rawValue == 1 { start = withDay(d, keep: start) } else { end = withDay(d, keep: end) }
            }
        }
    }

    /// 类型/时间/是否出校 任一变化都要重新拉审批人和动态表单
    private func reloadSetting() {
        guard !typeId.isEmpty else { return }
        vm.loadLeaveSetting(typeId: typeId,
                            start: dtFull.string(from: start),
                            end: dtFull.string(from: end),
                            isOut: isOut ? 1 : 0,
                            province: province, city: city, street: street)
    }

    private func submit(_ save: Int) {
        guard let s = vm.leaveSetting.value else { reloadSetting(); return }
        let teacher = s.teachers.first
        var body: [String: Any] = [
            "id": "",
            "leaveTypeId": typeId,
            "leaveType": typeName,
            "leaveSettingId": s.id,
            "beginTime": dtFull.string(from: start),
            "endTime": dtFull.string(from: end),
            "leaveLocation": jsonQuote(location),
            "isOutSchool": isOut ? "1" : "0",
            "emergencyContact": contact,
            "reason": reason,
            "destinationProvince": province,
            "destinationCity": city,
            "destinationStreet": street,
            "destinationLocation": [province, city, street].filter { !$0.isEmpty }.joined(),
            "outSchoolType": s.outSchoolType,
        ]
        if let teacher {
            body["approveName"] = teacher.name
            body["approveUserId"] = teacher.userId
            body["approveUserType"] = teacher.userType
        }
        vm.applyLeave(submit: save, body: body)
    }
}

private struct PickerTag: Identifiable {
    let rawValue: Int
    var id: Int { rawValue }
}

private struct TypeRow: View {
    let t: LeaveType
    let selected: Bool
    let onClick: () -> Void
    @Environment(\.pal) private var pal

    var body: some View {
        Button(action: onClick) {
            HStack {
                Text(t.name)
                    .font(.system(size: 14))
                    .foregroundStyle(selected ? pal.accent : pal.ink)
                Spacer()
                if selected { Text("已选").font(.system(size: 12)).foregroundStyle(pal.accent) }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity)
            .background(selected ? pal.accentSoft : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: Shape.s))
        }
        .pressable()
    }
}

private struct Field: View {
    let title: String
    @Binding var text: String
    var minHeight: CGFloat = 48
    @Environment(\.pal) private var pal

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 12)).foregroundStyle(pal.inkSub)
            if minHeight > 48 {
                TextEditor(text: $text)
                    .font(.system(size: 15))
                    .foregroundStyle(pal.ink)
                    .scrollContentBackground(.hidden)
                    .frame(height: minHeight)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(pal.fieldBg)
                    .overlay(RoundedRectangle(cornerRadius: Shape.s).stroke(pal.divider, lineWidth: 1))
            } else {
                TextField("", text: $text)
                    .font(.system(size: 15))
                    .foregroundStyle(pal.ink)
                    .padding(.horizontal, 12)
                    .frame(height: 48)
                    .background(pal.fieldBg)
                    .overlay(RoundedRectangle(cornerRadius: Shape.s).stroke(pal.divider, lineWidth: 1))
            }
        }
    }
}

// MARK: - 延期

private struct LeaveDelayView: View {
    @ObservedObject var vm: AppViewModel
    let id: String
    @Environment(\.pal) private var pal
    @Environment(\.dismiss) private var dismiss

    @State private var newEnd: Date? = nil
    @State private var reason = ""
    @State private var picking = false
    @State private var location = ""

    private var lv: LeaveDetail? { vm.leaveDetail.value }

    var body: some View {
        VStack(spacing: 0) {
            if let lv {
                ScrollView {
                    VStack(spacing: 12) {
                        SectionCard {
                            CardTitle(text: "原请假")
                            Spacer().frame(height: 6)
                            Row2(label: "类型", value: lv.leaveType)
                            Row2(label: "开始", value: lv.beginTime)
                            Row2(label: "原结束", value: lv.endTime)
                            Row2(label: "事由", value: lv.reason.isEmpty ? "-" : lv.reason)
                        }
                        SectionCard {
                            CardTitle(text: "延期到")
                            Spacer().frame(height: 8)
                            Row2(label: "新结束",
                                 value: newEnd.map { dtShow.string(from: $0) } ?? "点这里选择") {
                                picking = true
                            }
                            Spacer().frame(height: 8)
                            Field(title: "延期事由", text: $reason, minHeight: 84)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 20)
                }
                .frame(maxHeight: .infinity)

                VStack(alignment: .leading, spacing: 8) {
                    switch vm.action {
                    case .err(let m): Text(m).font(.system(size: 13)).foregroundStyle(pal.bad)
                    case .loading: Text("提交中…").font(.system(size: 13)).foregroundStyle(pal.inkSub)
                    default: EmptyView()
                    }
                    let s = vm.leaveSetting.value
                    PrimaryButton("提交延期", enabled: newEnd != nil && !reason.isEmpty && s != nil) {
                        guard let e = newEnd else { return }
                        let teacher = s?.teachers.first
                        var body: [String: Any] = [
                            "id": "",
                            "leavesId": id,
                            "leaveTypeId": lv.leaveTypeId,
                            "leaveType": lv.leaveType,
                            "leaveSettingId": s?.id ?? "",
                            "beginTime": lv.beginTime + ":00",
                            "endTime": dtFull.string(from: e),
                            "leaveLocation": jsonQuote(location),
                            "isOutSchool": "\(lv.isOutSchool)",
                            "outSchoolType": s?.outSchoolType ?? 0,
                            "reason": reason,
                            "emergencyContact": lv.emergencyContact,
                        ]
                        if let teacher {
                            body["approveName"] = teacher.name
                            body["approveUserId"] = teacher.userId
                            body["approveUserType"] = teacher.userType
                        }
                        vm.applyDelay(submit: 1, body: body)
                    }
                }
                .padding(16)
            } else {
                Loading()
            }
        }
        .background(pal.bg.ignoresSafeArea())
        .navigationTitle("申请延期")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            vm.loadLeaveDetail(id: id)
            Task { @MainActor in
                if let f = try? await Geo.fix() { location = f.address }
            }
        }
        .onChange(of: newEnd) { _, e in
            guard let d = lv, let e else { return }
            vm.loadLeaveSetting(typeId: d.leaveTypeId,
                                start: d.beginTime + ":00",
                                end: dtFull.string(from: e),
                                isOut: d.isOutSchool)
        }
        .onChange(of: lv?.id) { _, _ in
            guard let d = lv, let e = newEnd else { return }
            vm.loadLeaveSetting(typeId: d.leaveTypeId,
                                start: d.beginTime + ":00",
                                end: dtFull.string(from: e),
                                isOut: d.isOutSchool)
        }
        .onChange(of: actionKey(vm.action)) { _, k in
            if k.hasPrefix("ok:") {
                vm.clearAction()
                vm.loadLeaves()
                dismiss()
            }
        }
        .sheet(isPresented: $picking) {
            let initDate = newEnd
                ?? parseLeaveDate(lv?.endTime ?? "")
                ?? Date().addingTimeInterval(86400)
            DatePickSheet(initial: initDate) { d in
                newEnd = withDay(d, keep: initDate)
            }
        }
    }
}

private func parseLeaveDate(_ s: String) -> Date? {
    let f = DateFormatter()
    f.dateFormat = "yyyy-MM-dd HH:mm"
    return f.date(from: s)
}
