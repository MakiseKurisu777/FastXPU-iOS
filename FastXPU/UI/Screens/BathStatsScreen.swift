import SwiftUI
import Charts

/// 洗澡统计：概览 + 按月趋势 + 设备排行 + 全部记录。
/// 记录由 BathApi.allDebitRecords 翻页拉全（原来只取第 1 页 10 个月）。
struct BathStatsScreen: View {
    @ObservedObject var vm: AppViewModel
    @Environment(\.pal) private var pal

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                switch vm.bathRecords {
                case .ok(let months):
                    content(months)
                case .idle, .loading:
                    Loading().frame(height: 220)
                case .err(let m):
                    ErrorBox(message: m) { vm.loadBathRecords() }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 20)
        }
        .background(pal.bg.ignoresSafeArea())
        .navigationTitle("洗澡统计")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { vm.loadBathRecords() }
        .onAppear { vm.loadBathRecords() }
    }

    @ViewBuilder
    private func content(_ months: [BathMonth]) -> some View {
        let all = BathStat.flat(months)
        let total = BathStat.sum(all)
        let seconds = all.reduce(0) { $0 + $1.usedTime }

        SectionCard {
            CardTitle(text: "概览", trailing: "\(months.count) 个月 · \(all.count) 次")
            Spacer().frame(height: 12)
            HStack {
                Stat(label: "总花费", value: String(format: "%.2f", total), unit: "元")
                Spacer()
                Stat(label: "总次数", value: "\(all.count)", unit: "次")
                Spacer()
                Stat(label: "总时长", value: BathStat.dur(seconds), unit: "")
            }
            Spacer().frame(height: 12)
            ThinDivider()
            Spacer().frame(height: 12)
            HStack {
                Stat(label: "单次均价",
                     value: String(format: "%.2f", all.isEmpty ? 0 : total / Double(all.count)), unit: "元")
                Spacer()
                Stat(label: "单次均时",
                     value: BathStat.dur(all.isEmpty ? 0 : seconds / all.count), unit: "")
                Spacer()
                Stat(label: "月均",
                     value: String(format: "%.2f", months.isEmpty ? 0 : total / Double(months.count)), unit: "元")
            }
        }

        let monthly = BathStat.byMonth(months)
        if !monthly.isEmpty {
            SectionCard {
                CardTitle(text: "每月花费")
                Spacer().frame(height: 10)
                Chart(monthly, id: \.month) { m in
                    BarMark(x: .value("月份", m.month), y: .value("金额", m.amount))
                        .foregroundStyle(pal.accent)
                        .cornerRadius(3)
                }
                .chartYAxis {
                    AxisMarks(position: .leading) { v in
                        AxisGridLine()
                        AxisValueLabel {
                            if let n = v.as(Double.self) { Text(String(format: "%.0f", n)) }
                        }
                    }
                }
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 4)) { v in
                        AxisValueLabel {
                            if let s = v.as(String.self) { Text(String(s.suffix(5))) }
                        }
                    }
                }
                .frame(height: 170)
            }
        }

        let devices = BathStat.byDevice(all)
        if !devices.isEmpty {
            SectionCard {
                CardTitle(text: "设备排行", trailing: "共 \(devices.count) 台")
                Spacer().frame(height: 6)
                ForEach(Array(devices.prefix(10).enumerated()), id: \.offset) { i, d in
                    if i > 0 { ThinDivider() }
                    BathDeviceRow(rank: i + 1, d: d, total: total)
                }
            }
        }

        SectionCard {
            CardTitle(text: "全部记录", trailing: "\(all.count) 条")
            Spacer().frame(height: 6)
            if months.isEmpty {
                EmptyBox(text: "还没有洗澡记录")
            } else {
                ForEach(months, id: \.month) { m in
                    Text(m.month)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(pal.inkFaint)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 10)
                    ForEach(Array(m.details.enumerated()), id: \.offset) { _, d in
                        BathLine(d: d)
                    }
                }
            }
        }
    }
}

private struct BathDeviceRow: View {
    let rank: Int
    let d: BathStat.Device
    let total: Double
    @Environment(\.pal) private var pal

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("\(rank)").font(.system(size: 12, weight: .medium))
                    .foregroundStyle(pal.inkFaint).frame(width: 20, alignment: .leading)
                Text(d.name).font(.system(size: 14)).foregroundStyle(pal.ink).lineLimit(1)
                Spacer()
                Text(String(format: "%.2f", d.amount))
                    .font(.system(size: 14, weight: .medium)).foregroundStyle(pal.ink)
                Text("\(d.count) 次").font(.system(size: 11)).foregroundStyle(pal.inkFaint)
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Rectangle().fill(pal.divider)
                    Rectangle().fill(pal.accent)
                        .frame(width: g.size.width * (total > 0 ? CGFloat(d.amount / total) : 0))
                }
            }
            .frame(height: 3)
            .clipShape(Capsule())
        }
        .padding(.vertical, 8)
    }
}

private struct BathLine: View {
    let d: BathDetail
    @Environment(\.pal) private var pal

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(BathStat.shortName(d.deviceName))
                    .font(.system(size: 14)).foregroundStyle(pal.ink)
                Text("\(String(d.startTime.prefix(16))) · \(BathStat.dur(d.usedTime))")
                    .font(.system(size: 12)).foregroundStyle(pal.inkFaint)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(String(format: "%.2f", BathStat.amount(d)))
                .font(.system(size: 15, weight: .medium)).foregroundStyle(pal.ink)
        }
        .padding(.vertical, 10)
    }
}

/// 洗澡统计的纯计算。金额单位分，时长单位秒。
enum BathStat {
    struct MonthPoint { let month: String; let amount: Double; let count: Int }
    struct Device { let name: String; let amount: Double; let count: Int; let seconds: Int }

    static func amount(_ d: BathDetail) -> Double { Double(d.usedAmount) / 100 }
    static func flat(_ ms: [BathMonth]) -> [BathDetail] { ms.flatMap(\.details) }
    static func sum(_ l: [BathDetail]) -> Double { l.reduce(0) { $0 + amount($1) } }
    static func shortName(_ s: String) -> String {
        let last = s.components(separatedBy: "-").last ?? s
        return last.isEmpty ? s : last
    }
    static func dur(_ sec: Int) -> String {
        let h = sec / 3600, m = (sec % 3600) / 60
        if h > 0 { return "\(h) 时 \(m) 分" }
        return "\(m) 分 \(sec % 60) 秒"
    }

    static func byMonth(_ ms: [BathMonth]) -> [MonthPoint] {
        ms.map { MonthPoint(month: $0.month, amount: Double($0.totalAmount) / 100, count: $0.details.count) }
            .sorted { $0.month < $1.month }
    }

    static func byDevice(_ l: [BathDetail]) -> [Device] {
        var map: [String: (Double, Int, Int)] = [:]
        for d in l {
            let k = shortName(d.deviceName)
            let cur = map[k] ?? (0, 0, 0)
            map[k] = (cur.0 + amount(d), cur.1 + 1, cur.2 + d.usedTime)
        }
        return map.map { Device(name: $0.key, amount: $0.value.0, count: $0.value.1, seconds: $0.value.2) }
            .sorted { $0.amount > $1.amount }
    }
}
