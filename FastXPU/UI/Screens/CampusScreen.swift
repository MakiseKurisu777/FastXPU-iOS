import SwiftUI

private enum CampusTab: Int, CaseIterable {
    case wz, dorm, net
    var label: String {
        switch self {
        case .wz: return "学工"
        case .dorm: return "宿舍"
        case .net: return "校园网"
        }
    }
}

private let dt: DateFormatter = {
    let f = DateFormatter()
    f.dateFormat = "MM-dd HH:mm"
    return f
}()

private func fmt(_ ms: Int64) -> String {
    if ms <= 0 { return "-" }
    return dt.string(from: Date(timeIntervalSince1970: Double(ms) / 1000))
}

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

struct CampusScreen: View {
    @ObservedObject var vm: AppViewModel
    var onSign: () -> Void
    var onLeave: () -> Void
    var onLog: () -> Void
    var onYearly: () -> Void
    @Environment(\.pal) private var pal
    @State private var tab: CampusTab
    @State private var showInOut = false
    @State private var showDrSelf = false

    /// initialTab：0 学工 / 1 宿舍 / 2 校园网（主页三个入口各停在自己的 tab）
    init(vm: AppViewModel, initialTab: Int = 0,
         onSign: @escaping () -> Void = {},
         onLeave: @escaping () -> Void = {},
         onLog: @escaping () -> Void = {},
         onYearly: @escaping () -> Void = {}) {
        self.vm = vm
        self.onSign = onSign
        self.onLeave = onLeave
        self.onLog = onLog
        self.onYearly = onYearly
        _tab = State(initialValue: CampusTab(rawValue: initialTab) ?? .wz)
    }

    private func load(_ t: CampusTab) {
        switch t {
        case .wz:
            vm.loadWzUser(); vm.loadSigns(); vm.loadLeaves(); vm.loadNoticeCounts()
        case .dorm:
            vm.loadDorm()
        case .net:
            vm.loadNet(); vm.loadDevices(); vm.loadOnlineToday()
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            Segmented(labels: CampusTab.allCases.map(\.label),
                      selected: Binding(
                        get: { tab.rawValue },
                        set: { tab = CampusTab(rawValue: $0) ?? .wz }))
                .onChange(of: tab) { _, t in load(t) }
            Spacer().frame(height: 8)
            Group {
                switch tab {
                case .wz:
                    WzView(vm: vm, onSign: onSign, onLeave: onLeave, onYearly: onYearly,
                           onInOut: { vm.openInOut(); showInOut = true })
                case .dorm:
                    DormView(vm: vm)
                case .net:
                    NetView(vm: vm, onUnbind: { vm.openDrSelf(); showDrSelf = true })
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(pal.bg.ignoresSafeArea())
        .navigationTitle("校园")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("日志", action: onLog)
            }
        }
        .onAppear { load(tab) }
        .sheet(isPresented: $showInOut) {
            NavigationStack {
                switch vm.inOut {
                case .ok(let p):
                    OfficialPageScreen(page: p, title: "离返校申请", referer: Const.wz, tag: "inout")
                case .idle, .loading:
                    Loading(text: "正在打开离返校…")
                case .err(let m):
                    ErrorBox(message: m) { vm.openInOut() }
                }
            }
        }
        .sheet(isPresented: $showDrSelf) {
            NavigationStack {
                switch vm.drSelf {
                case .ok(let p):
                    OfficialPageScreen(page: p, title: "校园网自助系统", referer: Const.dr,
                                       tag: "drself", loadingText: "正在打开自助系统…")
                case .idle, .loading:
                    Loading(text: "正在打开自助系统…")
                case .err(let m):
                    ErrorBox(message: m) { vm.openDrSelf() }
                }
            }
        }
    }
}

/// 一行提示：有新东西要处理
private struct TipLine: View {
    let text: String
    @Environment(\.pal) private var pal

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "exclamationmark.circle.fill").font(.system(size: 11))
            Text(text).font(.system(size: 12))
            Spacer()
        }
        .foregroundStyle(pal.warn)
        .padding(.top, 6)
    }
}

// MARK: - 学工

private struct WzView: View {
    @ObservedObject var vm: AppViewModel
    let onSign: () -> Void
    let onLeave: () -> Void
    let onYearly: () -> Void
    let onInOut: () -> Void
    @Environment(\.pal) private var pal

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                Button(action: onSign) {
                    SectionCard {
                        let pending = vm.signs.value?.filter { $0.type == 0 && $0.signStatus != 2 }.count ?? 0
                        CardTitle(text: "签到", trailing: pending > 0 ? "\(pending) 条待签" : "进入")
                        Spacer().frame(height: 6)
                        switch vm.signs {
                        case .ok(let list):
                            if list.isEmpty {
                                EmptyBox(text: "暂无签到消息")
                            } else {
                                let next = list.first { $0.type == 0 && $0.signStatus != 2 } ?? list[0]
                                Text(next.signTitle)
                                    .font(.system(size: 14, weight: .medium)).foregroundStyle(pal.ink)
                                Spacer().frame(height: 3)
                                Text("\(fmt(next.start)) – \(fmt(next.end))")
                                    .font(.system(size: 12)).foregroundStyle(pal.inkSub)
                                if pending > 0 {
                                    TipLine(text: "有 \(pending) 个新签到还没完成")
                                }
                            }
                        case .idle, .loading:
                            Loading().frame(height: 48)
                        case .err(let m):
                            Text(m).font(.system(size: 13)).foregroundStyle(pal.bad)
                        }
                    }
                }
                .pressable()

                Button {
                    LeaveSeen.save(vm.leaves.value ?? [])
                    onLeave()
                } label: {
                    SectionCard {
                        CardTitle(text: "请假",
                                  trailing: vm.leaves.value.map { "\($0.count) 条" } ?? "进入")
                        Spacer().frame(height: 6)
                        switch vm.leaves {
                        case .ok(let list):
                            if list.isEmpty {
                                EmptyBox(text: "还没有请假记录")
                            } else {
                                let top = list[0]
                                Text("\(top.leaveType) · \(top.beginTime) → \(top.finalTime)")
                                    .font(.system(size: 14)).foregroundStyle(pal.ink)
                                if !top.reason.isEmpty {
                                    Spacer().frame(height: 3)
                                    Text(top.reason)
                                        .font(.system(size: 12)).foregroundStyle(pal.inkFaint)
                                        .lineLimit(1)
                                }
                                let changed = LeaveSeen.changed(list)
                                if changed > 0 {
                                    TipLine(text: "有 \(changed) 条请假状态更新了")
                                }
                            }
                        case .idle, .loading:
                            Loading().frame(height: 48)
                        case .err(let m):
                            Text(m).font(.system(size: 13)).foregroundStyle(pal.bad)
                        }
                    }
                }
                .pressable()

                Button {
                    YearlySeen.mark()
                    onYearly()
                } label: {
                    SectionCard {
                        CardTitle(text: "问卷填写", trailing: "进入")
                        Spacer().frame(height: 4)
                        Text("年度考核测评（官方页面）")
                            .font(.system(size: 12)).foregroundStyle(pal.inkFaint)
                        if let last = YearlySeen.last() {
                            Spacer().frame(height: 3)
                            Text("上次打开：\(last.formatted(date: .abbreviated, time: .shortened))")
                                .font(.system(size: 12)).foregroundStyle(pal.inkSub)
                        } else {
                            TipLine(text: "还没在这里确认过填写状态")
                        }
                    }
                }
                .pressable()

                Button(action: onInOut) {
                    SectionCard {
                        CardTitle(text: "离返校申请", trailing: "进入")
                        Spacer().frame(height: 4)
                        Text("打开官方离返校页面办理")
                            .font(.system(size: 12)).foregroundStyle(pal.inkFaint)
                    }
                }
                .pressable()

                SectionCard {
                    CardTitle(text: "学生信息")
                    Spacer().frame(height: 8)
                    switch vm.wzUser {
                    case .ok(let u):
                        InfoGrid(pairs: [
                            ("姓名", u.name), ("学号", u.number),
                            ("学院", u.college), ("专业", u.major),
                            ("班级", u.classes), ("学历", u.degree),
                            ("校区", u.area), ("宿舍", "\(u.location) \(u.dorm)"),
                            ("手机", u.phone), ("邮箱", u.email),
                        ])
                    case .idle, .loading:
                        Loading().frame(height: 120)
                    case .err(let m):
                        Text(m).font(.system(size: 13)).foregroundStyle(pal.bad)
                    }
                }

                SectionCard {
                    CardTitle(text: "通知未读")
                    Spacer().frame(height: 12)
                    switch vm.noticeCounts {
                    case .ok(let c):
                        HStack {
                            Stat(label: "类型一", value: "\(c.count1)")
                            Spacer()
                            Stat(label: "类型二", value: "\(c.count2)")
                            Spacer()
                            Stat(label: "类型三", value: "\(c.count3)")
                            Spacer()
                            Stat(label: "类型四", value: "\(c.count4)")
                        }
                    case .idle, .loading:
                        Loading().frame(height: 60)
                    case .err(let m):
                        Text(m).font(.system(size: 13)).foregroundStyle(pal.bad)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 20)
        }
        .refreshable {
            vm.loadWzUser()
            vm.loadSigns()
            vm.loadLeaves()
            vm.loadNoticeCounts()
        }
    }
}

// MARK: - 宿舍

private struct DormView: View {
    @ObservedObject var vm: AppViewModel

    var body: some View {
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
                    .padding(.horizontal, 16)
                    .padding(.bottom, 20)
                }
                .refreshable { vm.loadDorm() }
            }
        case .idle, .loading:
            Loading()
        case .err(let m):
            ErrorBox(message: m) { vm.loadDorm() }
        }
    }
}

private struct DormCard: View {
    let r: DormRoom
    @Environment(\.pal) private var pal

    var body: some View {
        SectionCard {
            CardTitle(text: "\(r.buildingName) \(r.roomName)", trailing: r.roomType)
            Spacer().frame(height: 12)
            HStack {
                Stat(label: "剩余电量",
                     value: r.surplusElectric.map { String(format: "%.2f", $0) } ?? "未接入",
                     unit: r.surplusElectric != nil ? "度" : "")
                Spacer()
                Stat(label: "欠费",
                     value: r.arrears.map { String(format: "%.2f", $0) } ?? "-",
                     unit: r.arrears != nil ? "元" : "")
                Spacer()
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

private struct NetView: View {
    @ObservedObject var vm: AppViewModel
    let onUnbind: () -> Void
    @Environment(\.pal) private var pal

    /// 这台设备现在是否在线 + 最近一次登录用的 IP
    private func onlineInfo(_ mac: String) -> (Bool, String) {
        guard let logs = vm.onlineLogs.value else { return (false, "") }
        let key = NetNote.norm(mac)
        guard let last = logs.first(where: { NetNote.norm($0.mac) == key }) else { return (false, "") }
        return (last.logoutTime == 0, last.ip)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                SectionCard {
                    CardTitle(text: "账户", trailing: vm.net.value?.serviceName)
                    Spacer().frame(height: 12)
                    switch vm.net {
                    case .ok(let n):
                        HStack {
                            Stat(label: "已用流量", value: String(format: "%.1f", n.useFlowMb / 1024), unit: "GB")
                            Spacer()
                            Stat(label: "已用时长", value: "\(n.useTimeMin / 60)", unit: "小时")
                            Spacer()
                            Stat(label: "余额", value: String(format: "%.2f", n.leftMoney), unit: "元")
                        }
                        Spacer().frame(height: 12)
                        ThinDivider()
                        Spacer().frame(height: 8)
                        InfoGrid(pairs: [
                            ("账号", n.userName), ("姓名", n.realName),
                            ("套餐", n.groupName), ("装机位置", n.installLocal),
                            ("下行", String(format: "%.2f GB", n.downFlowMb / 1024)),
                            ("上行", String(format: "%.2f GB", n.upFlowMb / 1024)),
                            ("终端上限", "\(n.ipMaxCount) 台"),
                            ("剩余时长", "\(n.leftTime / 60) 小时"),
                        ])
                    case .idle, .loading:
                        Loading().frame(height: 120)
                    case .err(let m):
                        Text(m).font(.system(size: 13)).foregroundStyle(pal.bad)
                    }
                }

                SectionCard {
                    let list = vm.devices.value ?? []
                    let onlineCount = list.filter { onlineInfo($0.mac).0 }.count
                    CardTitle(text: "在线设备",
                              trailing: list.isEmpty ? nil : "\(list.count) 台 · 在线 \(onlineCount) 台")
                    Spacer().frame(height: 6)
                    switch vm.devices {
                    case .ok(let list):
                        if list.isEmpty {
                            EmptyBox(text: "没有绑定设备")
                        } else {
                            ForEach(Array(list.enumerated()), id: \.offset) { i, dv in
                                if i > 0 { ThinDivider() }
                                let info = onlineInfo(dv.mac)
                                DeviceRow(d: dv, online: info.0, lastIp: info.1, onUnbind: onUnbind)
                            }
                            Spacer().frame(height: 6)
                            Text("解绑会在校园网自助系统里打开，登录后进「服务 → 我的设备」点解除绑定")
                                .font(.system(size: 11)).foregroundStyle(pal.inkFaint)
                        }
                    case .idle, .loading:
                        Loading().frame(height: 90)
                    case .err(let m):
                        Text(m).font(.system(size: 13)).foregroundStyle(pal.bad)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 20)
        }
        .refreshable {
            vm.loadNet()
            vm.loadDevices()
            vm.loadOnlineToday()
        }
    }
}

private struct DeviceRow: View {
    let d: NetDevice
    let online: Bool
    let lastIp: String
    let onUnbind: () -> Void
    @Environment(\.pal) private var pal
    @State private var note = ""
    @State private var editing = false
    @State private var draft = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 15)).foregroundStyle(pal.inkSub)
                Text(d.kind).font(.system(size: 14, weight: .medium)).foregroundStyle(pal.ink)
                if !note.isEmpty {
                    Text(note).font(.system(size: 12)).foregroundStyle(pal.accent)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(pal.accent.opacity(0.12))
                        .clipShape(Capsule())
                }
                Spacer()
                Text(online ? "在线" : "离线")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(online ? pal.ok : pal.inkFaint)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background((online ? pal.ok : pal.inkFaint).opacity(0.12))
                    .clipShape(Capsule())
            }
            Text("\(d.mac) · \(lastIp.isEmpty ? d.ip : lastIp)")
                .font(.system(size: 12, design: .monospaced)).foregroundStyle(pal.inkSub)
            HStack(spacing: 10) {
                Text("绑定 \(String(d.bindTime.prefix(10)))")
                    .font(.system(size: 11)).foregroundStyle(pal.inkFaint)
                Spacer()
                Button("备注") { draft = note; editing = true }
                    .font(.system(size: 12)).foregroundStyle(pal.accent)
                Button("解绑", action: onUnbind)
                    .font(.system(size: 12)).foregroundStyle(pal.bad)
            }
        }
        .padding(.vertical, 10)
        .onAppear { note = NetNote.get(d.mac) }
        .alert("设备备注", isPresented: $editing) {
            TextField("例如：我的手机 / 室友电脑", text: $draft)
            Button("取消", role: .cancel) {}
            Button("保存") {
                NetNote.set(d.mac, draft)
                note = NetNote.get(d.mac)
            }
        } message: {
            Text("备注跟 MAC 地址绑定（\(d.mac)）。MAC 是网卡地址不会变，IP 会随校园网 DHCP 变。")
        }
    }

    private var icon: String {
        let k = d.kind.lowercased()
        if k.contains("pc") || k.contains("电脑") || k.contains("计算机") { return "desktopcomputer" }
        if k.contains("平板") || k.contains("pad") { return "ipad" }
        return "iphone"
    }
}
