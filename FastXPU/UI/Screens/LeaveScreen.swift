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
private enum LeaveRoute: Hashable {
    case detail(String)
    case proof(String)
    case apply
    case delay(String)
    case supplement(String, LeaveSupplement)
}

private enum LeaveSupplement: Hashable {
    case delays, trips
    var title: String { self == .delays ? "延期信息" : "行程单" }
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

    var body: some View {
        Group {
            switch vm.leaves {
            case .ok(let list) where !list.isEmpty:
                List {
                    Section("请假记录") {
                        ForEach(list, id: \.id) { leave in
                            NavigationLink(value: LeaveRoute.detail(leave.id)) {
                                LeaveSummaryRow(leave: leave)
                            }
                        }
                    }
                }
                .campusList()
                .refreshable { vm.loadLeaves() }
            case .ok:
                ContentUnavailableView("暂无请假记录", systemImage: "calendar")
            case .idle, .loading:
                Loading(text: "正在读取请假记录…")
            case .err(let message):
                ErrorBox(message: message) { vm.loadLeaves() }
            }
        }
        .navigationTitle("请假")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink(value: LeaveRoute.apply) {
                    Label("申请请假", systemImage: "plus")
                }
            }
        }
        .onAppear { vm.loadLeaves() }
        .navigationDestination(for: LeaveRoute.self) { route in
            switch route {
            case .detail(let id): LeaveDetailView(vm: vm, id: id)
            case .proof(let id): LeaveProofView(vm: vm, id: id)
            case .apply: LeaveApplyView(vm: vm)
            case .delay(let id): LeaveDelayView(vm: vm, id: id)
            case .supplement(let id, let kind): LeaveSupplementScreen(vm: vm, id: id, kind: kind)
            }
        }
    }
}

private struct LeaveStatusLabel: View {
    let status: Int
    @Environment(\.pal) private var pal

    var body: some View {
        let tone = leaveStatusColor(status, pal)
        Text(leaveStatus(status))
            .font(.caption.weight(.semibold))
            .foregroundStyle(tone)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(tone.opacity(0.12), in: Capsule())
    }
}

private struct LeaveSummaryRow: View {
    let leave: Leave
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let headerLayout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
        VStack(alignment: .leading, spacing: 5) {
            headerLayout {
                Label(leave.leaveType, systemImage: "calendar.badge.clock").font(.headline)
                if !typeSize.isAccessibilitySize { Spacer(minLength: 4) }
                LeaveStatusLabel(status: leave.status)
            }
            Text("\(leave.beginTime) 至 \(leave.finalTime)")
                .font(.subheadline).foregroundStyle(.secondary)
            if !leave.reason.isEmpty {
                Text(leave.reason).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            if !leave.destination.isEmpty {
                Label(leave.destination, systemImage: "location")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - 详情

private struct LeaveDetailView: View {
    @ObservedObject var vm: AppViewModel
    let id: String
    @Environment(\.pal) private var pal
    @Environment(\.dismiss) private var dismiss
    @State private var terminating = false
    @State private var pending: Decision?

    private enum Decision: String, Identifiable {
        case pdf = "下载假条"
        case revoke = "撤回请假"
        case delete = "删除请假"
        var id: String { rawValue }
    }

    var body: some View {
        Group {
            switch vm.leaveDetail {
            case .ok(let leave) where leave.id == id:
                List {
                    information(leave)
                    relatedRecords(leave)
                    approval(leave)
                    studentInformation(leave)
                    actions(leave)
                }
                .campusList()
                .refreshable { vm.loadLeaveDetail(id: id) }
            case .idle, .loading, .ok:
                Loading(text: "正在读取请假详情…")
            case .err(let message):
                ErrorBox(message: message) { vm.loadLeaveDetail(id: id) }
            }
        }
        .navigationTitle("请假详情")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            vm.clearPdf()
            if !vm.action.isLoading { vm.clearAction() }
            vm.loadLeaveDetail(id: id)
        }
        .alert(item: $pending) { decision in
            switch decision {
            case .pdf:
                Alert(title: Text(decision.rawValue), message: Text("假条将发送到学工系统已绑定的邮箱。"),
                      primaryButton: .default(Text("发送")) { vm.sendLeavePdf(id: id) },
                      secondaryButton: .cancel(Text("取消")))
            case .revoke:
                Alert(title: Text(decision.rawValue),
                      primaryButton: .destructive(Text("撤回")) { vm.revokeLeave(id: id) },
                      secondaryButton: .cancel(Text("取消")))
            case .delete:
                Alert(title: Text(decision.rawValue),
                      primaryButton: .destructive(Text("删除")) { vm.deleteLeave(id: id) },
                      secondaryButton: .cancel(Text("取消")))
            }
        }
        .onChange(of: actionKey(vm.action)) { _, key in
            if key.hasPrefix("ok:") {
                vm.clearAction()
                vm.loadLeaves()
                dismiss()
            }
        }
    }

    @ViewBuilder
    private func information(_ leave: LeaveDetail) -> some View {
        Section {
            LabeledContent {
                LeaveStatusLabel(status: leave.status)
            } label: {
                Text(leave.leaveType.isEmpty ? "请假" : leave.leaveType).font(.headline)
            }
            LabeledContent("开始时间", value: leave.beginTime)
            LabeledContent("结束时间", value: leave.endTime)
            LabeledContent("是否出校", value: leave.isOutSchool == 1 ? "是" : "否")
            if !leave.destination.isEmpty { LabeledContent("去向", value: leave.destination) }
            if !leave.emergencyContact.isEmpty { LabeledContent("紧急联系人", value: leave.emergencyContact) }
            if !leave.submitTime.isEmpty { LabeledContent("提交时间", value: leave.submitTime) }
            if !leave.leaveLocation.isEmpty { LabeledContent("请假位置", value: leave.leaveLocation) }
        }
        if !leave.reason.isEmpty {
            Section("请假事由") { Text(leave.reason).textSelection(.enabled) }
        }
        if !leave.attachments.isEmpty {
            Section("附件") {
                ForEach(Array(leave.attachments.enumerated()), id: \.element) { index, url in
                    NavigationLink {
                        StudentWebScreen(vm: vm, attachment: url)
                    } label: {
                        Label("附件 \(index + 1)", systemImage: "paperclip")
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func relatedRecords(_ leave: LeaveDetail) -> some View {
        Section("相关记录") {
            NavigationLink(value: LeaveRoute.supplement(id, .delays)) {
                Label("延期信息", systemImage: "calendar.badge.clock")
            }
            NavigationLink(value: LeaveRoute.supplement(id, .trips)) {
                Label("行程单", systemImage: "map")
            }
            if canProof(leave.status) {
                NavigationLink(value: LeaveRoute.proof(id)) {
                    Label("请假凭证", systemImage: "qrcode")
                }
            }
        }
        if !leave.terminatedAt.isEmpty || !leave.terminatedBy.isEmpty {
            Section("销假详情") {
                if !leave.terminatedBy.isEmpty { LabeledContent("销假人", value: leave.terminatedBy) }
                if !leave.terminatedAt.isEmpty { LabeledContent("销假时间", value: leave.terminatedAt) }
            }
        }
    }

    private func approval(_ leave: LeaveDetail) -> some View {
        Section("审批流程") {
            if leave.approves.isEmpty {
                if !leave.teacherName.isEmpty { LabeledContent("审批人", value: leave.teacherName) }
                if !leave.teacherPhone.isEmpty { LabeledContent("联系电话", value: leave.teacherPhone) }
                if leave.teacherName.isEmpty && leave.teacherPhone.isEmpty {
                    Text("暂无审批记录").foregroundStyle(.secondary)
                }
            } else {
                ForEach(Array(leave.approves.enumerated()), id: \.offset) { _, record in
                    ApprovalRow(record: record)
                }
            }
        }
    }

    private func studentInformation(_ leave: LeaveDetail) -> some View {
        Section {
            DisclosureGroup("学生信息") {
                LabeledContent("姓名", value: leave.name)
                LabeledContent("学号", value: leave.number)
                LabeledContent("学院", value: leave.college)
                LabeledContent("班级", value: leave.classesName)
                LabeledContent("宿舍", value: [leave.location, leave.dorm].filter { !$0.isEmpty }.joined(separator: " "))
            }
        }
    }

    @ViewBuilder
    private func actions(_ leave: LeaveDetail) -> some View {
        let status = leave.status
        let mayRevoke = canRevoke(status) && leave.leaveType != "集体请假"
        if canTerminate(status) || canPdf(status) || canDelay(status) || mayRevoke || canDelete(status)
            || vm.action.error != nil || vm.pdf.error != nil {
            Section("办理") {
                if canTerminate(status) {
                    Button {
                        Task { await doTerminate() }
                    } label: {
                        Label(terminating ? "正在定位…" : "销假", systemImage: "checkmark.circle")
                    }
                    .disabled(terminating || vm.action.isLoading)
                }
                if canDelay(status) {
                    NavigationLink(value: LeaveRoute.delay(id)) {
                        Label("申请延期", systemImage: "calendar.badge.plus")
                    }
                }
                if canPdf(status) {
                    Button { pending = .pdf } label: { Label("下载假条", systemImage: "envelope") }
                        .disabled(vm.pdf.isLoading)
                }
                if mayRevoke {
                    Button("撤回请假", role: .destructive) { pending = .revoke }
                        .disabled(vm.action.isLoading)
                }
                if canDelete(status) {
                    Button("删除记录", role: .destructive) { pending = .delete }
                        .disabled(vm.action.isLoading)
                }
                if vm.action.isLoading { ProgressView("正在提交…") }
                if vm.pdf.isLoading { ProgressView("正在发送假条…") }
                if let message = vm.action.error ?? vm.pdf.error {
                    Text(message).font(.footnote).foregroundStyle(pal.bad)
                }
                if let result = vm.pdf.value {
                    Label("假条已发送到邮箱", systemImage: "checkmark.circle.fill").foregroundStyle(pal.ok)
                    if !result.0.isEmpty { LabeledContent("文件", value: result.0) }
                    if !result.1.isEmpty { LabeledContent("解压密码", value: result.1).textSelection(.enabled) }
                }
            }
        }
    }

    /// 销假：官方流程是 getArea 拿围栏 -> 地图组件定位 -> terminateLeaves{id, terminateGPS: 围栏 JSON}
    @MainActor
    private func doTerminate() async {
        guard !terminating else { return }
        terminating = true
        defer { terminating = false }
        do {
            if !GeoFetcher.shared.hasPermission() { await GeoFetcher.shared.requestPermission() }
            guard GeoFetcher.shared.hasPermission() else { throw XpuError("需要定位权限才能销假") }
            let a = try await vm.studentServices().leaveArea()
            let f = try await Geo.fix()
            let inside: Bool
            if a.shape == 1 {
                guard let points = parsePolygon(a.polygonJson), points.count >= 3 else {
                    throw XpuError("学校未返回有效的销假范围")
                }
                inside = inPolygon(lat: f.latitude, lng: f.longitude, pts: points)
            } else {
                inside = Geo.distanceMeters(f.latitude, f.longitude, a.latitude, a.longitude) <= Double(a.radius)
            }
            guard inside else { throw XpuError("当前位置不在学校允许的销假范围内") }
            vm.terminateLeave(id: id, areaJson: a.raw)
        } catch {
            vm.action = .err(error.localizedDescription)
        }
    }
}

private struct LeaveSupplementScreen: View {
    let vm: AppViewModel
    let id: String
    let kind: LeaveSupplement
    @State private var data: Ui<Records> = .idle
    @State private var retry = 0

    private enum Records {
        case delays([String])
        case trips([LeaveTrip])
    }

    var body: some View {
        List {
            Section {
                switch data {
                case .idle, .loading:
                    ProgressView("正在读取\(kind.title)…")
                case .err(let message):
                    Text(message).foregroundStyle(.secondary)
                    Button("重新加载") { retry += 1 }
                case .ok(.delays(let delays)):
                    if delays.isEmpty { Text("暂无延期记录").foregroundStyle(.secondary) }
                    ForEach(Array(delays.enumerated()), id: \.element) { index, recordID in
                        NavigationLink("第 \(index + 1) 次延期") {
                            LeaveSavedRecordScreen(vm: vm, id: recordID, kind: .delays)
                        }
                    }
                case .ok(.trips(let trips)):
                    if trips.isEmpty { Text("暂无行程记录").foregroundStyle(.secondary) }
                    ForEach(trips) { trip in
                        NavigationLink {
                            LeaveSavedRecordScreen(vm: vm, id: trip.id, kind: .trips)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                let cities = [trip.startCity, trip.endCity].filter { !$0.isEmpty }
                                Text(cities.isEmpty ? trip.vehicle : cities.joined(separator: " 至 "))
                                Text([trip.vehicle, trip.startTime].filter { !$0.isEmpty }.joined(separator: " · "))
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            if kind == .trips {
                Section {
                    NavigationLink {
                        StudentWebScreen(vm: vm, title: "学校请假页面", path: "/h5/mobile/leave2/index/publish")
                    } label: {
                        Label("到学校请假页面管理行程", systemImage: "arrow.up.right.square")
                    }
                }
            }
        }
        .campusList()
        .navigationTitle(kind.title)
        .refreshable { await load() }
        .task(id: retry) { await load() }
    }

    private func load() async {
        guard !data.isLoading else { return }
        data = .loading
        do {
            let api = try vm.studentServices()
            let result: Records
            switch kind {
            case .delays: result = .delays(try await api.delayList(leavesId: id))
            case .trips: result = .trips(try await api.leaveTrips(leavesId: id))
            }
            data = Task.isCancelled ? .idle : .ok(result)
        } catch {
            data = Task.isCancelled ? .idle : .err(error.localizedDescription)
        }
    }
}

private struct LeaveSavedRecordScreen: View {
    let vm: AppViewModel
    let id: String
    let kind: LeaveSupplement
    @State private var data: Ui<Record> = .idle
    @State private var retry = 0

    private enum Record {
        case delay(LeaveDetail)
        case trip(LeaveTrip)
    }

    var body: some View {
        List {
            switch data {
            case .idle, .loading:
                ProgressView("正在读取详情…")
            case .err(let message):
                Text(message).foregroundStyle(.secondary)
                Button("重新加载") { retry += 1 }
            case .ok(.delay(let detail)):
                Section("延期详情") {
                    LabeledContent("状态", value: leaveStatus(detail.status))
                    LabeledContent("开始", value: detail.beginTime)
                    LabeledContent("结束", value: detail.endTime)
                    LabeledContent("延期位置", value: detail.leaveLocation)
                    if !detail.reason.isEmpty { Text(detail.reason) }
                }
                if !detail.approves.isEmpty {
                    Section("审批记录") {
                        ForEach(Array(detail.approves.enumerated()), id: \.offset) { _, approval in
                            ApprovalRow(record: approval)
                        }
                    }
                }
            case .ok(.trip(let trip)):
                Section("行程详情") {
                    LabeledContent("交通工具", value: trip.vehicle)
                    if !trip.number.isEmpty { LabeledContent("车次／班次", value: trip.number) }
                    if !trip.station.isEmpty { LabeledContent("到达站", value: trip.station) }
                    LabeledContent("出发城市", value: trip.startCity)
                    LabeledContent("到达城市", value: trip.endCity)
                    LabeledContent("开始时间", value: trip.startTime)
                    LabeledContent("结束时间", value: trip.endTime)
                }
            }
        }
        .campusList()
        .navigationTitle(kind == .delays ? "延期详情" : "行程详情")
        .task(id: retry) {
            data = .loading
            do {
                let api = try vm.studentServices()
                let result: Record
                switch kind {
                case .delays: result = .delay(try await api.leaveDetail(leavesId: id))
                case .trips: result = .trip(try await api.leaveTrip(id: id))
                }
                data = Task.isCancelled ? .idle : .ok(result)
            } catch {
                data = Task.isCancelled ? .idle : .err(error.localizedDescription)
            }
        }
    }
}

private struct ApprovalRow: View {
    let record: LeaveApprove
    @Environment(\.pal) private var pal

    var body: some View {
        let name = [record.name, record.userType].filter { !$0.isEmpty }.joined(separator: " · ")
        let status: (String, Color) = switch record.isPass {
        case 20: ("已通过", pal.ok)
        case 61: ("已退回", pal.bad)
        case 10: ("待审核", pal.warn)
        default: ("", .secondary)
        }
        VStack(alignment: .leading, spacing: 5) {
            LabeledContent {
                if !status.0.isEmpty { Text(status.0).font(.caption.bold()).foregroundStyle(status.1).padding(7).background(status.1.opacity(0.12), in: Capsule()) }
            } label: {
                Text(name).font(.subheadline.weight(.semibold))
            }
            if !record.createTime.isEmpty { Text(record.createTime).font(.footnote).foregroundStyle(.secondary) }
            if !record.context.isEmpty { Text(record.context).font(.subheadline) }
        }
        .padding(.vertical, 3)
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
                            Label("西安工程大学学生请假凭证", systemImage: "checkmark.seal")
                                .font(.headline).foregroundStyle(pal.ink)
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
                    .screenContent(maxWidth: 580)
                }
            case .idle, .loading:
                Loading(text: "正在读取请假凭证…")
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

// MARK: - 请假表单

private func roundToHour(_ date: Date) -> Date {
    Calendar.current.dateInterval(of: .hour, for: date)?.start ?? date
}

private func parseLeaveDate(_ value: String) -> Date? {
    dtShow.date(from: String(value.replacingOccurrences(of: "T", with: " ").prefix(16)))
}

private struct LeaveSettingsQuery: Hashable {
    let type: String
    let start: String
    let end: String
    let isOut: Bool
    var province = ""
    var city = ""
    var street = ""
}

private struct LeaveSettingsView<Content: View>: View {
    let vm: AppViewModel
    let query: LeaveSettingsQuery?
    @ViewBuilder let content: (Ui<LeaveSetting>) -> Content
    @State private var result: Ui<LeaveSetting> = .idle
    @State private var loadedQuery: LeaveSettingsQuery?
    @State private var retry = 0

    private struct Request: Hashable {
        let query: LeaveSettingsQuery?
        let retry: Int
    }

    var body: some View {
        content(query == nil ? .idle : (loadedQuery == query ? result : .loading))
            .task(id: Request(query: query, retry: retry)) { await load() }
            .refreshable { retry += 1 }
    }

    private func load() async {
        guard let query else {
            loadedQuery = nil
            result = .idle
            return
        }
        loadedQuery = query
        result = .loading
        do {
            try await Task.sleep(for: .milliseconds(240))
            let setting = try await vm.studentServices().leaveSetting(
                leaveTypeId: query.type, startTime: query.start, endTime: query.end,
                isOut: query.isOut ? 1 : 0, province: query.province, city: query.city, street: query.street)
            if !Task.isCancelled, loadedQuery == query { result = .ok(setting) }
        } catch {
            if !Task.isCancelled, loadedQuery == query { result = .err(error.localizedDescription) }
        }
    }
}

private struct LeaveApprovalSection: View {
    let vm: AppViewModel
    let setting: Ui<LeaveSetting>

    var body: some View {
        Section("审批") {
            switch setting {
            case .idle:
                Text("选择类型和时段后显示审批人").foregroundStyle(.secondary)
            case .loading:
                ProgressView("正在读取审批设置…")
            case .err(let message):
                Text(message).font(.footnote).foregroundStyle(.secondary)
            case .ok(let value):
                if value.teachers.isEmpty {
                    Text("学校暂未返回审批人").foregroundStyle(.secondary)
                } else {
                    ForEach(Array(value.teachers.enumerated()), id: \.offset) { _, teacher in
                        LabeledContent(teacher.userType.isEmpty ? "审批人" : teacher.userType, value: teacher.name)
                    }
                }
                if !value.fields.isEmpty { schoolForm }
            }
        }
    }

    private var schoolForm: some View {
        NavigationLink {
            StudentWebScreen(vm: vm, title: "学校请假", path: "/h5/mobile/leave2/index/publish")
        } label: {
            Label("填写学校表单与附件", systemImage: "paperclip")
        }
    }
}

private struct LeaveLocationRow: View {
    @Binding var location: String
    @State private var locating = false
    @State private var failure: String?

    var body: some View {
        Button {
            Task { await locate() }
        } label: {
            LabeledContent {
                if locating {
                    ProgressView().accessibilityLabel("正在定位")
                } else {
                    Text(location.isEmpty ? "获取位置" : location)
                        .multilineTextAlignment(.trailing)
                        .foregroundStyle(location.isEmpty ? Color.accentColor : .secondary)
                }
            } label: {
                Label("当前位置", systemImage: "location")
            }
        }
        .disabled(locating)
        .task {
            if location.isEmpty && GeoFetcher.shared.hasPermission() { await locate() }
        }
        if let failure { Text(failure).font(.footnote).foregroundStyle(.secondary) }
    }

    private func locate() async {
        guard !locating else { return }
        locating = true
        failure = nil
        defer { locating = false }
        if !GeoFetcher.shared.hasPermission() { await GeoFetcher.shared.requestPermission() }
        do { location = try await Geo.fix().address }
        catch { failure = error.localizedDescription }
    }
}

private struct LeaveApplyView: View {
    @ObservedObject var vm: AppViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.pal) private var pal

    @State private var typeId = ""
    @State private var start = roundToHour(Date().addingTimeInterval(3600))
    @State private var end = Calendar.current.date(bySettingHour: 18, minute: 0, second: 0,
                                                   of: Date().addingTimeInterval(86400)) ?? Date()
    @State private var isOut = false
    @State private var province = ""
    @State private var city = ""
    @State private var street = ""
    @State private var reason = ""
    @State private var contact = ""
    @State private var location = ""
    @State private var submitted = false

    private var query: LeaveSettingsQuery? {
        guard !typeId.isEmpty, end > start else { return nil }
        return LeaveSettingsQuery(type: typeId, start: dtFull.string(from: start), end: dtFull.string(from: end),
                                  isOut: isOut, province: isOut ? province : "",
                                  city: isOut ? city : "", street: isOut ? street : "")
    }

    var body: some View {
        LeaveSettingsView(vm: vm, query: query) { phase in
            let setting = phase.value
            let ready = query != nil && setting != nil
                && !reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !contact.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !vm.action.isLoading
            Form {
                requestFields
                Section("事由与联系") {
                    TextField("请假事由", text: $reason, axis: .vertical)
                        .lineLimit(3...6)
                    TextField("紧急联系人电话", text: $contact)
                        .keyboardType(.phonePad)
                        .textContentType(.telephoneNumber)
                    LeaveLocationRow(location: $location)
                }
                LeaveApprovalSection(vm: vm, setting: phase)
                if submitted && (vm.action.isLoading || vm.action.error != nil) {
                    Section {
                        if vm.action.isLoading { ProgressView("正在提交…") }
                        if let error = vm.action.error { Text(error).foregroundStyle(pal.bad) }
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("存草稿") { if let setting { submit(0, setting: setting) } }
                        .disabled(!ready)
                }
            }
            .safeAreaInset(edge: .bottom) {
                PrimaryButton("提交请假", enabled: ready) {
                    if let setting { submit(1, setting: setting) }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
                .background(.regularMaterial)
            }
        }
        .navigationTitle("申请请假")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            vm.loadLeaveTypes()
            if !vm.action.isLoading { vm.clearAction() }
        }
        .onChange(of: actionKey(vm.action)) { _, key in
            if submitted && key.hasPrefix("ok:") {
                vm.clearAction()
                vm.loadLeaves()
                dismiss()
            }
        }
    }

    private var requestFields: some View {
        Section("请假信息") {
            switch vm.leaveTypes {
            case .ok(let types):
                Picker("请假类型", selection: $typeId) {
                    Text("请选择").tag("")
                    ForEach(types, id: \.id) { Text($0.name).tag($0.id) }
                }
                .pickerStyle(.navigationLink)
            case .idle, .loading:
                ProgressView("正在读取假别…")
            case .err(let message):
                Text(message).font(.footnote).foregroundStyle(.secondary)
                Button("重新读取假别") { vm.loadLeaveTypes() }
            }
            DatePicker("开始时间", selection: $start)
            DatePicker("结束时间", selection: $end)
            if end <= start {
                Text("结束时间须晚于开始时间").font(.footnote).foregroundStyle(pal.bad)
            }
            Toggle("是否出校", isOn: $isOut)
            if isOut {
                TextField("省", text: $province)
                TextField("市", text: $city)
                TextField("详细地址", text: $street)
            }
        }
    }

    private func submit(_ mode: Int, setting: LeaveSetting) {
        guard let query, let type = vm.leaveTypes.value?.first(where: { $0.id == typeId }) else { return }
        var body: [String: Any] = [
            "id": "",
            "leaveTypeId": query.type,
            "leaveType": type.name,
            "leaveSettingId": setting.id,
            "beginTime": query.start,
            "endTime": query.end,
            "leaveLocation": jsonQuote(location),
            "isOutSchool": query.isOut ? "1" : "0",
            "emergencyContact": contact.trimmingCharacters(in: .whitespacesAndNewlines),
            "reason": reason.trimmingCharacters(in: .whitespacesAndNewlines),
            "destinationProvince": query.province,
            "destinationCity": query.city,
            "destinationStreet": query.street,
            "destinationLocation": [query.province, query.city, query.street].joined(),
            "outSchoolType": setting.outSchoolType,
        ]
        if let teacher = setting.teachers.first {
            body["approveName"] = teacher.name
            body["approveUserId"] = teacher.userId
            body["approveUserType"] = teacher.userType
        }
        submitted = true
        vm.applyLeave(submit: mode, body: body)
    }
}

private struct LeaveDelayView: View {
    @ObservedObject var vm: AppViewModel
    let id: String
    @Environment(\.pal) private var pal
    @Environment(\.dismiss) private var dismiss
    @State private var newEnd: Date?
    @State private var reason = ""
    @State private var location = ""
    @State private var submitted = false

    var body: some View {
        Group {
            switch vm.leaveDetail {
            case .ok(let leave) where leave.id == id: editor(for: leave)
            case .err(let message): ErrorBox(message: message) { vm.loadLeaveDetail(id: id) }
            default: Loading(text: "正在读取原请假…")
            }
        }
        .navigationTitle("申请延期")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            vm.loadLeaveDetail(id: id)
            if !vm.action.isLoading { vm.clearAction() }
        }
        .onChange(of: actionKey(vm.action)) { _, key in
            if submitted && key.hasPrefix("ok:") {
                vm.clearAction()
                vm.loadLeaves()
                dismiss()
            }
        }
    }

    private func editor(for leave: LeaveDetail) -> some View {
        let previousEnd = parseLeaveDate(leave.endTime)
        let selected = newEnd ?? (previousEnd ?? .now).addingTimeInterval(3600)
        let query = settings(for: leave, selected: selected, previousEnd: previousEnd)
        return LeaveSettingsView(vm: vm, query: query) { phase in
            let setting = phase.value
            Form {
                Section("原请假") {
                    LabeledContent("类型", value: leave.leaveType)
                    LabeledContent("开始", value: leave.beginTime)
                    LabeledContent("原结束", value: leave.endTime)
                    if !leave.reason.isEmpty { LabeledContent("事由", value: leave.reason) }
                }
                Section("延期") {
                    DatePicker("新结束时间", selection: Binding(get: { selected }, set: { newEnd = $0 }))
                    if query == nil {
                        Text("新结束时间须晚于原结束时间").font(.footnote).foregroundStyle(pal.bad)
                    }
                    TextField("延期事由", text: $reason, axis: .vertical).lineLimit(3...6)
                    LeaveLocationRow(location: $location)
                }
                LeaveApprovalSection(vm: vm, setting: phase)
                if let error = vm.action.error, submitted {
                    Text(error).font(.footnote).foregroundStyle(pal.bad)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom) {
                let ready = setting != nil
                    && !reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !vm.action.isLoading
                PrimaryButton(vm.action.isLoading ? "正在提交…" : "提交延期", enabled: ready) {
                    if let query, let setting { submit(query, leave: leave, setting: setting) }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
                .background(.regularMaterial)
            }
        }
    }

    private func settings(for leave: LeaveDetail, selected: Date, previousEnd: Date?) -> LeaveSettingsQuery? {
        guard let previousEnd, let begin = parseLeaveDate(leave.beginTime), selected > previousEnd else { return nil }
        return LeaveSettingsQuery(type: leave.leaveTypeId, start: dtFull.string(from: begin),
                                  end: dtFull.string(from: selected), isOut: leave.isOutSchool == 1)
    }

    private func submit(_ query: LeaveSettingsQuery, leave: LeaveDetail, setting: LeaveSetting) {
        var body: [String: Any] = [
            "id": "",
            "leavesId": id,
            "leaveTypeId": query.type,
            "leaveType": leave.leaveType,
            "leaveSettingId": setting.id,
            "beginTime": query.start,
            "endTime": query.end,
            "leaveLocation": jsonQuote(location),
            "isOutSchool": String(leave.isOutSchool),
            "outSchoolType": setting.outSchoolType,
            "reason": reason.trimmingCharacters(in: .whitespacesAndNewlines),
            "emergencyContact": leave.emergencyContact,
        ]
        if let teacher = setting.teachers.first {
            body["approveName"] = teacher.name
            body["approveUserId"] = teacher.userId
            body["approveUserType"] = teacher.userType
        }
        submitted = true
        vm.applyDelay(submit: 1, body: body)
    }
}
