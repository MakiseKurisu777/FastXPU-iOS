import SwiftUI

/// 校园网设备备注。
/// 备注绑 MAC：MAC 是网卡硬件地址，不随 IP 变；校园网 IP 是 DHCP 分配的，会变。
enum NetNote {
    static func norm(_ mac: String) -> String {
        mac.replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: ":", with: "")
            .replacingOccurrences(of: " ", with: "")
            .uppercased()
    }
    private static func key(_ mac: String) -> String { "net.note." + norm(mac) }
    static func get(_ mac: String) -> String {
        UserDefaults.standard.string(forKey: key(mac)) ?? ""
    }
    static func set(_ mac: String, _ v: String) {
        let t = v.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { UserDefaults.standard.removeObject(forKey: key(mac)) }
        else { UserDefaults.standard.set(t, forKey: key(mac)) }
    }
}

/// 请假状态快照：用来发现「状态更新」
enum LeaveSeen {
    private static let key = "leave.seen"

    static func map() -> [String: Int] {
        UserDefaults.standard.dictionary(forKey: key) as? [String: Int] ?? [:]
    }

    /// 相比上次看到的快照，有几条状态变了
    static func changed(_ list: [Leave]) -> Int {
        let old = map()
        var n = 0
        for l in list where old[l.id] != nil && old[l.id] != l.status { n += 1 }
        return n
    }

    static func save(_ list: [Leave]) {
        var m: [String: Int] = [:]
        for l in list { m[l.id] = l.status }
        UserDefaults.standard.set(m, forKey: key)
    }
}

/// 问卷填写：官方没有「是否未填」接口，只能按上次打开时间提示
enum YearlySeen {
    private static let key = "yearly.lastOpen"

    static func last() -> Date? {
        let t = UserDefaults.standard.double(forKey: key)
        return t > 0 ? Date(timeIntervalSince1970: t) : nil
    }

    static func mark() { UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: key) }
}

// MARK: - 学工

struct StudentAffairsScreen: View {
    @ObservedObject var vm: AppViewModel
    let onSign: () -> Void
    let onLeave: () -> Void
    let onYearly: () -> Void
    @Environment(\.pal) private var pal
    @State private var showInOut = false

    private var signSummary: String {
        guard let list = vm.signs.value else { return vm.signs.isLoading ? "正在读取…" : "查看签到记录" }
        let pending = list.filter { $0.type == 0 && $0.signStatus != 2 }
        if let next = pending.first { return "\(pending.count) 条待签 · \(next.signTitle)" }
        return "暂无待签"
    }

    private var leaveSummary: String {
        guard let list = vm.leaves.value else { return vm.leaves.isLoading ? "正在读取…" : "申请与审批记录" }
        let changed = LeaveSeen.changed(list)
        if changed > 0 { return "\(changed) 条请假状态有更新" }
        return list.isEmpty ? "暂无请假记录" : "查看最近 \(list.count) 条记录"
    }

    var body: some View {
        List {
            Section("学生事务") {
                serviceButton("签到", icon: "location", detail: signSummary, action: onSign)
                serviceButton("请假", icon: "calendar.badge.clock", detail: leaveSummary) {
                    if let leaves = vm.leaves.value { LeaveSeen.save(leaves) }
                    onLeave()
                }
                serviceButton("离返校", icon: "arrow.left.arrow.right", detail: "批次、申请与审批进度") { showInOut = true }
            }
            Section("问卷与测评") {
                NavigationLink {
                    StudentSurveyScreen(vm: vm)
                } label: {
                    row("学工问卷", icon: "list.bullet.clipboard", detail: "查看和填写学校发布的问卷")
                }
                serviceButton("年度考核测评", icon: "chart.bar.xaxis", detail: yearlySummary) {
                    YearlySeen.mark()
                    onYearly()
                }
            }
            Section("学生信息") {
                switch vm.wzUser {
                case .ok(let student):
                    LabeledContent("姓名", value: student.name)
                    LabeledContent("学院", value: student.college)
                    DisclosureGroup("完整学生信息") {
                        LabeledContent("学号", value: student.number)
                        LabeledContent("专业", value: student.major)
                        LabeledContent("班级", value: student.classes)
                        LabeledContent("学历", value: student.degree)
                        LabeledContent("校区", value: student.area)
                        LabeledContent("宿舍", value: "\(student.location) \(student.dorm)")
                        LabeledContent("手机", value: student.phone)
                        LabeledContent("邮箱", value: student.email)
                    }
                case .idle, .loading:
                    ProgressView("正在读取学生信息…")
                case .err(let message):
                    Button("重新读取学生信息") { vm.loadWzUser() }
                        .accessibilityHint(message)
                }
            }
            Section("通知") {
                switch vm.noticeCounts {
                case .ok(let count):
                    DisclosureGroup("未读通知 · \(count.count1 + count.count2 + count.count3 + count.count4)") {
                        LabeledContent("类型一", value: "\(count.count1)")
                        LabeledContent("类型二", value: "\(count.count2)")
                        LabeledContent("类型三", value: "\(count.count3)")
                        LabeledContent("类型四", value: "\(count.count4)")
                    }
                case .idle, .loading:
                    ProgressView("正在读取未读通知…")
                case .err:
                    Button("重新读取未读通知") { vm.loadNoticeCounts() }
                }
            }
        }
        .campusList()
        .navigationTitle("学工")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { load() }
        .task {
            if case .idle = vm.wzUser { vm.loadWzUser() }
            if case .idle = vm.signs { vm.loadSigns() }
            if case .idle = vm.leaves { vm.loadLeaves() }
            if case .idle = vm.noticeCounts { vm.loadNoticeCounts() }
        }
        .sheet(isPresented: $showInOut) {
            NavigationStack { InOutScreen(vm: vm) }
        }
    }

    private func load() {
        vm.loadWzUser()
        vm.loadSigns()
        vm.loadLeaves()
        vm.loadNoticeCounts()
    }

    private var yearlySummary: String {
        guard let last = YearlySeen.last() else { return "打开学校测评页面" }
        return "上次打开 \(last.formatted(date: .abbreviated, time: .shortened))"
    }

    private func serviceButton(_ title: String, icon: String, detail: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                row(title, icon: icon, detail: detail)
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .pressable()
    }

    private func row(_ title: String, icon: String, detail: String) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.body.weight(.medium)).foregroundStyle(.primary)
                Text(detail).font(.footnote).foregroundStyle(.secondary)
            }
        } icon: {
            ServiceIcon(symbol: icon)
        }
        .padding(.vertical, 3)
    }
}

// MARK: - 宿舍

struct DormView: View {
    @ObservedObject var vm: AppViewModel

    var body: some View {
        Group {
            switch vm.dorm {
            case .ok(let list):
                if list.isEmpty {
                    EmptyBox(text: "没有宿舍信息")
                } else {
                    ScrollView {
                        VStack(spacing: 12) {
                            ForEach(Array(list.enumerated()), id: \.offset) { _, r in
                                DormCard(r: r)
                            }
                        }
                        .screenContent()
                    }
                    .refreshable { vm.loadDorm() }
                }
            case .idle, .loading:
                Loading()
            case .err(let m):
                ErrorBox(message: m) { vm.loadDorm() }
            }
        }
        .navigationTitle("宿舍")
        .navigationBarTitleDisplayMode(.inline)
        .task { if case .idle = vm.dorm { vm.loadDorm() } }
    }
}

private struct DormCard: View {
    let r: DormRoom
    @Environment(\.pal) private var pal

    var body: some View {
        SectionCard {
            HStack { ServiceIcon(symbol: "bed.double.fill"); CardTitle(text: "\(r.buildingName) \(r.roomName)", trailing: r.roomType) }
            Spacer().frame(height: 12)
            MetricRow {
                Stat(label: "剩余电量",
                     value: r.surplusElectric.map { String(format: "%.2f", $0) } ?? "未接入",
                     unit: r.surplusElectric != nil ? "度" : "")
                Stat(label: "欠费",
                     value: r.arrears.map { String(format: "%.2f", $0) } ?? "-",
                     unit: r.arrears != nil ? "元" : "")
                Stat(label: "床位", value: "\(r.checkedBeds)/\(r.totalBeds)")
            }
            Spacer().frame(height: 12)
            ThinDivider()
            Spacer().frame(height: 6)
            Row2(label: "室友", value: r.residents.joined(separator: "、"))
            if let t = r.collectTime { Row2(label: "采集时间", value: t) }
        }
    }
}

// MARK: - 校园网

struct NetView: View {
    @ObservedObject var vm: AppViewModel
    @State private var showSelfService = false

    private func latestLog(for mac: String) -> OnlineLog? {
        let key = NetNote.norm(mac)
        guard !key.isEmpty else { return nil }
        return vm.onlineLogs.value?.filter { NetNote.norm($0.mac) == key }.max { $0.loginTime < $1.loginTime }
    }

    var body: some View {
        List {
            Section("用量与余额") {
                switch vm.net {
                case .ok(let account):
                    HStack(spacing: 14) {
                        ServiceIcon(symbol: "wifi")
                        VStack(alignment: .leading, spacing: 3) {
                            Text("已用流量").font(.subheadline).foregroundStyle(.secondary)
                            Text(traffic(account.useFlowMb)).font(.title.bold()).monospacedDigit()
                        }
                    }.padding(.vertical, 6)
                    LabeledContent("已用时长", value: duration(account.useTimeMin))
                    LabeledContent("账户余额", value: String(format: "%.2f 元", account.leftMoney))
                    DisclosureGroup("账户与套餐详情") {
                        if !account.userName.isEmpty { LabeledContent("账号", value: account.userName) }
                        if !account.realName.isEmpty { LabeledContent("姓名", value: account.realName) }
                        if !account.serviceName.isEmpty { LabeledContent("服务", value: account.serviceName) }
                        if !account.groupName.isEmpty { LabeledContent("套餐", value: account.groupName) }
                        if !account.installLocal.isEmpty { LabeledContent("装机位置", value: account.installLocal) }
                        LabeledContent("下行流量", value: traffic(account.downFlowMb))
                        LabeledContent("上行流量", value: traffic(account.upFlowMb))
                        LabeledContent("终端上限", value: "\(account.ipMaxCount) 台")
                        LabeledContent("剩余时长", value: duration(account.leftTime))
                    }
                case .idle, .loading:
                    ProgressView("正在读取校园网账户…")
                case .err(let message):
                    Text(message).font(.footnote).foregroundStyle(.secondary)
                    Button("重新读取账户") { vm.loadNet() }
                }
            }

            Section("绑定设备") {
                switch vm.devices {
                case .ok(let devices):
                    if devices.isEmpty {
                        Label("暂无绑定设备", systemImage: "laptopcomputer").foregroundStyle(.secondary)
                    }
                    ForEach(Array(devices.enumerated()), id: \.offset) { _, device in
                        let log = latestLog(for: device.mac)
                        NavigationLink {
                            NetDeviceDetails(device: device, log: log, manage: openSelfService)
                        } label: {
                            NetDeviceRow(device: device, log: log)
                        }
                    }
                case .idle, .loading:
                    ProgressView("正在读取绑定设备…")
                case .err(let message):
                    Text(message).font(.footnote).foregroundStyle(.secondary)
                    Button("重新读取绑定设备") { vm.loadDevices() }
                }
            }

            Section {
                Button(action: openSelfService) {
                    Label("校园网自助服务", systemImage: "arrow.up.right.square")
                }
            }
        }
        .campusList()
        .navigationTitle("校园网")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if case .idle = vm.net { vm.loadNet() }
            if case .idle = vm.devices { vm.loadDevices() }
            if case .idle = vm.onlineLogs { vm.loadOnlineToday() }
        }
        .refreshable {
            vm.loadNet()
            vm.loadDevices()
            vm.loadOnlineToday()
        }
        .sheet(isPresented: $showSelfService) {
            NavigationStack {
                switch vm.drSelf {
                case .ok(let page):
                    OfficialPageScreen(page: page, title: "校园网自助服务", referer: Const.dr,
                                       tag: "drself", loadingText: "正在打开自助服务…")
                case .idle, .loading:
                    selfServiceStatus { Loading(text: "正在登录校园网…") }
                case .err(let message):
                    selfServiceStatus { ErrorBox(message: message) { vm.openDrSelf() } }
                }
            }
        }
    }

    private func openSelfService() {
        vm.openDrSelf()
        showSelfService = true
    }

    private func selfServiceStatus<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .navigationTitle("校园网自助服务")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { showSelfService = false } } }
    }

    private func traffic(_ mb: Double) -> String {
        mb >= 1024 ? String(format: "%.2f GB", mb / 1024) : String(format: "%.1f MB", mb)
    }

    private func duration(_ minutes: Int64) -> String {
        if minutes < 60 { return "\(minutes) 分钟" }
        return "\(minutes / 60) 小时 \(minutes % 60) 分钟"
    }
}

private extension NetDevice {
    var displayKind: String { kind.isEmpty ? "网络设备" : kind }

    var symbol: String {
        let value = kind.lowercased()
        if value.contains("pc") || value.contains("电脑") || value.contains("计算机") { return "desktopcomputer" }
        if value.contains("平板") || value.contains("pad") { return "ipad" }
        return "iphone"
    }
}

private struct NetDeviceRow: View {
    let device: NetDevice
    let log: OnlineLog?
    @Environment(\.pal) private var pal
    @State private var note = ""

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 4) {
                Text(note.isEmpty ? device.displayKind : note).font(.subheadline.weight(.semibold))
                if let log {
                    Text(log.logoutTime == 0 ? "在线" : "离线")
                        .font(.footnote)
                        .foregroundStyle(log.logoutTime == 0 ? pal.ok : pal.inkSub)
                } else if !note.isEmpty {
                    Text(device.displayKind).font(.footnote).foregroundStyle(.secondary)
                }
            }
        } icon: {
            ServiceIcon(symbol: device.symbol)
        }
        .padding(.vertical, 4)
        .onAppear { note = NetNote.get(device.mac) }
    }
}

private struct NetDeviceDetails: View {
    let device: NetDevice
    let log: OnlineLog?
    let manage: () -> Void
    @State private var note = ""

    var body: some View {
        Form {
            Section("设备") {
                HStack { ServiceIcon(symbol: device.symbol); Text(device.displayKind).font(.headline) }
                if !device.mac.isEmpty { LabeledContent("MAC 地址", value: device.mac) }
                if let ip = log?.ip, !ip.isEmpty {
                    LabeledContent("最近 IP", value: ip)
                } else if !device.ip.isEmpty {
                    LabeledContent("IP 地址", value: device.ip)
                }
                if !device.bindTime.isEmpty { LabeledContent("绑定时间", value: device.bindTime) }
                if let log { LabeledContent("状态", value: log.logoutTime == 0 ? "在线" : "离线") }
            }
            if !device.mac.isEmpty {
                Section("备注") {
                    TextField("添加设备备注", text: $note)
                        .onChange(of: note) { _, value in NetNote.set(device.mac, value) }
                }
            }
            Section {
                Button(action: manage) {
                    Label("在学校自助服务中管理", systemImage: "arrow.up.right.square")
                }
            }
        }
        .navigationTitle("设备详情")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { note = NetNote.get(device.mac) }
    }
}
