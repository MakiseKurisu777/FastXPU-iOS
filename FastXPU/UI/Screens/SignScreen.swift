import SwiftUI

private let dot: DateFormatter = {
    let f = DateFormatter()
    f.dateFormat = "yyyy.MM.dd HH:mm"
    return f
}()

private func fmtDot(_ ms: Int64) -> String {
    if ms <= 0 { return "-" }
    return dot.string(from: Date(timeIntervalSince1970: Double(ms) / 1000))
}

private func modeName(_ mode: Int) -> String {
    switch mode {
    case 0: return "现场签到"
    case 1: return "校区签到"
    case 2: return "定位签到"
    case 3: return "宿舍签到"
    default: return "签到"
    }
}

private func statusText(_ status: Int, _ type: Int) -> String {
    let s: String
    switch status {
    case 0: s = "未开始"
    case 1: s = "进行中"
    default: s = "已结束"
    }
    let t: String
    switch type {
    case 1: t = "已签到"
    case 2: t = "已请假"
    default: t = "未签到"
    }
    return "\(s) - \(t)"
}

/// 详情页路由：只带加载参数，列表数据从 vm 里回查
struct SignRoute: Hashable {
    let id: String
    let schoolId: String
    let signId: String
}

struct SignScreen: View {
    @ObservedObject var vm: AppViewModel
    @Environment(\.pal) private var pal

    var body: some View {
        Group {
            switch vm.signs {
            case .ok(let list):
                if list.isEmpty {
                    EmptyBox(text: "暂无签到消息")
                } else {
                    let sorted = list.sorted { a, b in
                        let ea = a.signStatus == 2, eb = b.signStatus == 2
                        if ea != eb { return !ea }
                        return a.start > b.start
                    }
                    ScrollView {
                        VStack(spacing: 12) {
                            ForEach(sorted, id: \.id) { s in
                                NavigationLink(value: SignRoute(id: s.id, schoolId: s.schoolId, signId: s.signId)) {
                                    SignCard(s: s)
                                }
                                .buttonStyle(PressableStyle())
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.bottom, 20)
                    }
                    .refreshable { vm.loadSigns() }
                }
            case .idle, .loading:
                Loading()
            case .err(let m):
                ErrorBox(message: m) { vm.loadSigns() }
            }
        }
        .background(pal.bg.ignoresSafeArea())
        .navigationTitle("签到")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(for: SignRoute.self) { r in
            SignDetailView(vm: vm, route: r)
        }
        .onAppear { vm.loadSigns() }
    }
}

private struct SignCard: View {
    let s: SignItem
    @Environment(\.pal) private var pal

    private func statusColor() -> Color {
        if s.signStatus == 1 && s.type == 0 { return pal.warn }
        if s.type == 1 { return pal.ok }
        return pal.inkFaint
    }

    var body: some View {
        SectionCard {
            HStack {
                Tag(text: modeName(s.signMode))
                Spacer()
                Text(statusText(s.signStatus, s.type))
                    .font(.system(size: 12)).foregroundStyle(statusColor())
            }
            Spacer().frame(height: 8)
            Text(s.signTitle)
                .font(.system(size: 16, weight: .medium)).foregroundStyle(pal.ink)
            Spacer().frame(height: 8)
            Row2(label: "签到时间", value: "\(fmtDot(s.start)) – \(fmtDot(s.end))")
            Row2(label: "签到校区",
                 value: s.areas.isEmpty ? "-" : "\(s.areas.count) 个（\(s.areas.map(\.name).joined(separator: "、"))）")
            Row2(label: "发布人", value: "\(s.createName)-\(s.createCollege)")
        }
    }
}

private struct Tag: View {
    let text: String
    @Environment(\.pal) private var pal

    var body: some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(pal.accent)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(pal.accentSoft)
            .clipShape(RoundedRectangle(cornerRadius: 6))
    }
}

private struct SignDetailView: View {
    @ObservedObject var vm: AppViewModel
    let route: SignRoute
    @Environment(\.pal) private var pal
    @State private var locating = false

    private var seed: SignItem? { vm.signs.value?.first { $0.id == route.id } }

    private func statusColor(_ s: SignItem) -> Color {
        if s.signStatus == 1 && s.type == 0 { return pal.warn }
        if s.type == 1 { return pal.ok }
        return pal.inkFaint
    }

    var body: some View {
        Group {
            switch vm.signDetail {
            case .ok(let s):
                VStack(spacing: 0) {
                    ScrollView {
                        VStack(spacing: 12) {
                            SectionCard {
                                Tag(text: modeName(s.signMode))
                                Spacer().frame(height: 10)
                                Text(s.signTitle)
                                    .font(.system(size: 18, weight: .medium)).foregroundStyle(pal.ink)
                                Spacer().frame(height: 6)
                                Text("\(fmtDot(s.start)) 至 \(fmtDot(s.end))")
                                    .font(.system(size: 13)).foregroundStyle(pal.inkSub)
                                Spacer().frame(height: 6)
                                Text("\(s.createName)（\(s.createCollege)）发布")
                                    .font(.system(size: 13)).foregroundStyle(pal.inkSub)
                            }

                            SectionCard {
                                CardTitle(text: "基本信息")
                                Spacer().frame(height: 6)
                                Row2(label: "签到状态", value: statusText(s.signStatus, s.type),
                                     valueColor: statusColor(s))
                                Row2(label: "签到校区",
                                     value: s.areas.isEmpty ? "-" : s.areas.map(\.name).joined(separator: "、"))
                                Row2(label: "签到内容", value: s.signContext.isEmpty ? "-" : s.signContext)
                            }

                            if s.type != 1 {
                                Button { vm.syncSign(signId: s.signId) } label: {
                                    SectionCard {
                                        Text("签到状态未同步，点这里手动同步")
                                            .font(.system(size: 13)).foregroundStyle(pal.accent)
                                    }
                                }
                                .pressable()
                            }

                            SectionCard {
                                CardTitle(text: "签到记录")
                                Spacer().frame(height: 6)
                                if s.date > 0 {
                                    Row2(label: "签到时间", value: fmtDot(s.date))
                                    Row2(label: "签到校区", value: s.area.isEmpty ? "-" : s.area)
                                } else {
                                    EmptyBox(text: "还没有签到记录")
                                }
                            }

                            if !s.areas.isEmpty && s.signMode == 1 {
                                FenceCard(areas: s.areas)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.bottom, 20)
                    }
                    .frame(maxHeight: .infinity)

                    // 底部操作区
                    VStack(alignment: .leading, spacing: 8) {
                        switch vm.action {
                        case .ok(let t): Text(t).font(.system(size: 13)).foregroundStyle(pal.ok)
                        case .err(let m): Text(m).font(.system(size: 13)).foregroundStyle(pal.bad)
                        case .loading: Text("提交中…").font(.system(size: 13)).foregroundStyle(pal.inkSub)
                        case .idle: EmptyView()
                        }
                        if s.signStatus == 2 {
                            GhostButton("已结束", enabled: false) {}
                        } else if s.signStatus == 0 {
                            GhostButton("未开始", enabled: false) {}
                        } else if s.type == 1 {
                            GhostButton("已签到", enabled: false) {}
                        } else if s.signMode == 1 || s.signMode == 2 {
                            PrimaryButton(locating ? "定位中…" : "立即签到", enabled: !locating) {
                                if GeoFetcher.shared.hasPermission() {
                                    locating = true
                                } else {
                                    Task { @MainActor in
                                        await GeoFetcher.shared.requestPermission()
                                        if GeoFetcher.shared.hasPermission() { locating = true }
                                    }
                                }
                            }
                        } else if s.signMode == 0 && (s.signMethod == 1 || s.signMethod == 2) {
                            GhostButton("需现场扫码，去官方小程序完成", enabled: false) {}
                        } else {
                            GhostButton("该签到方式需在官方小程序里完成", enabled: false) {}
                        }
                    }
                    .padding(16)
                }
            case .idle, .loading:
                Loading()
            case .err(let m):
                ErrorBox(message: m) {
                    vm.loadSignDetail(id: route.id, schoolId: route.schoolId, signId: route.signId)
                }
            }
        }
        .background(pal.bg.ignoresSafeArea())
        .navigationTitle("签到详情")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            vm.loadSignDetail(id: route.id, schoolId: route.schoolId, signId: route.signId)
        }
        .onChange(of: locating) { _, l in
            if l { Task { @MainActor in await doSign() } }
        }
    }

    /// 拿到定位后按签到模式提交
    @MainActor
    private func doSign() async {
        guard let s = vm.signDetail.value ?? seed else {
            locating = false
            return
        }
        do {
            let f = try await Geo.fix()
            switch s.signMode {
            case 1:
                let hit = s.areas.first {
                    Geo.distanceMeters(f.latitude, f.longitude, $0.latitude, $0.longitude) <= Double($0.radius)
                }
                if let hit {
                    vm.signByArea(id: s.id, schoolId: s.schoolId, signId: s.signId,
                                  areaId: hit.id, areaName: hit.name, lat: f.latitude, lng: f.longitude)
                } else {
                    vm.clearAction()
                }
            case 2:
                vm.signByLocation(id: s.id, schoolId: s.schoolId, signId: s.signId,
                                  lat: f.latitude, lng: f.longitude,
                                  country: f.country, province: f.province, city: f.city,
                                  district: f.district, street: f.street)
            default:
                vm.clearAction()
            }
        } catch {
            vm.clearAction()
        }
        locating = false
    }
}

private struct FenceCard: View {
    let areas: [SignArea]

    var body: some View {
        SectionCard {
            CardTitle(text: "签到范围")
            Spacer().frame(height: 6)
            ForEach(Array(areas.enumerated()), id: \.offset) { i, a in
                if i > 0 { ThinDivider() }
                Row2(label: a.name,
                     value: a.shape == 0
                        ? "圆心 \(String(format: "%.4f", a.latitude)), \(String(format: "%.4f", a.longitude)) · 半径 \(a.radius) 米"
                        : "多边形围栏")
            }
        }
    }
}
