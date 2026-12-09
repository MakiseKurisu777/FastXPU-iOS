import SwiftUI
import Charts

/// 消费统计：概览 + 按日趋势 + 商户排行 + 全部流水。
/// 范围 30/90/180 天 = 1/3/6 个自然月，按月切片 + 月内分页拉全（官方流水页同样只给 6 个月）。
struct TradeStatsScreen: View {
    @ObservedObject var vm: AppViewModel
    @Environment(\.pal) private var pal
    @State private var days = 0
    @State private var onlySpend = true
    @State private var pickedDay: String?
    /// 平均口径：默认只算有消费的日子
    @State private var avgMode: ActivityWindow.Mode = .activeOnly

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                Segmented(labels: TradeRange.options.map { TradeRange.label($0) },
                          selected: Binding(
                            get: { TradeRange.options.firstIndex(of: days) ?? 1 },
                            set: { days = TradeRange.options[$0] }))
                switch vm.trades {
                case .ok(let list):
                    content(list)
                case .idle, .loading:
                    Loading().frame(height: 220)
                case .err(let m):
                    ErrorBox(message: m) { vm.loadTradesRange(days: days) }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 20)
        }
        .background(pal.bg.ignoresSafeArea())
        .navigationTitle("消费统计")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { vm.loadTradesRange(days: days) }
        .onAppear { vm.loadTradesRange(days: days) }
        .onChange(of: days) { _, d in vm.loadTradesRange(days: d) }
    }

    private func noteText(_ w: ActivityWindow.Result) -> String {
        switch avgMode {
        case .full:
            return "完整口径：日均/月均按区间 \(w.total) 天算，不剔除任何日子"
        case .gaps:
            return "剔除空档：按 \(w.onCampus) 天算，已去掉 \(w.idle) 天连续 ≥\(ActivityWindow.idleRunDays) 天无消费的间隔（消费仍计入总额）"
        case .activeOnly:
            return "只算有消费的日子：按 \(w.active) 天算（区间共 \(w.total) 天，其中 \(w.total - w.active) 天没消费）"
        }
    }

    @ViewBuilder
    private func content(_ list: [Trade]) -> some View {
        let spends = TradeStat.spends(list)
        let incomes = TradeStat.incomes(list)
        let baths = TradeStat.baths(list)
        let total = TradeStat.sum(spends)
        let spanDates = TradeStat.range(list)
        let spendDays = Set(spends.map { TradeStat.day($0) })
        let win = spanDates.map {
            ActivityWindow.analyze(daysWithSpend: spendDays, from: $0.0, to: $0.1)
        } ?? ActivityWindow.Result(total: 30, idle: 0, onCampus: 30, active: 30, gaps: [])
        let denom = win.denom(avgMode)

        if let r = spanDates {
            Text("共 \(list.count) 笔 · \(r.0) ~ \(r.1)")
                .font(.system(size: 12)).foregroundStyle(pal.inkFaint)
                .frame(maxWidth: .infinity, alignment: .leading)
        }

        SectionCard {
            CardTitle(text: "概览", trailing: days <= 0 ? "全部（近 \(TradeRange.maxMonths) 个月）" : "近 \(vm.tradesDays) 天")
            Spacer().frame(height: 10)
            Segmented(labels: ActivityWindow.Mode.allCases.map { $0.label },
                      selected: Binding(
                        get: { avgMode.rawValue },
                        set: { avgMode = ActivityWindow.Mode(rawValue: $0) ?? .activeOnly }))
            Spacer().frame(height: 12)
            HStack {
                Stat(label: "消费总额", value: String(format: "%.2f", total), unit: "元")
                Spacer()
                Stat(label: "笔数", value: "\(spends.count)", unit: "笔")
                Spacer()
                Stat(label: "日均", value: String(format: "%.2f", total / Double(denom)), unit: "元")
            }
            Spacer().frame(height: 12)
            ThinDivider()
            Spacer().frame(height: 12)
            HStack {
                Stat(label: "最大单笔", value: String(format: "%.2f", TradeStat.max(spends)), unit: "元")
                Spacer()
                Stat(label: "平均每笔",
                     value: String(format: "%.2f", spends.isEmpty ? 0 : total / Double(spends.count)), unit: "元")
                Spacer()
                Stat(label: "充值/补助", value: String(format: "%.2f", TradeStat.sum(incomes)), unit: "元")
            }
            let months = Set(spends.map { String($0.date.prefix(7)) }).count
            if months > 0 {
                Spacer().frame(height: 12)
                ThinDivider()
                Spacer().frame(height: 12)
                HStack {
                    Stat(label: "月均", value: String(format: "%.2f", total / Double(denom) * 30), unit: "元")
                    Spacer()
                    Stat(label: "有记录月份", value: "\(months)", unit: "个月")
                    Spacer()
                    Stat(label: "统计天数", value: "\(denom)", unit: "天")
                }
                Spacer().frame(height: 8)
                Text(noteText(win))
                    .font(.system(size: 11)).foregroundStyle(pal.inkFaint)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if avgMode == .gaps {
                    ForEach(Array(win.gaps.prefix(3).enumerated()), id: \.offset) { _, g in
                        Text("空档 \(g.from) ~ \(g.to)（\(g.days) 天）")
                            .font(.system(size: 11)).foregroundStyle(pal.inkFaint)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }

        if !baths.isEmpty {
            Text("洗澡 \(String(format: "%.2f", TradeStat.sum(baths))) 元（\(baths.count) 笔）已从消费里剔除，详见「洗澡统计」")
                .font(.system(size: 12)).foregroundStyle(pal.inkSub)
                .frame(maxWidth: .infinity, alignment: .leading)
        }

        let daily = TradeStat.byDay(spends)
        if !daily.isEmpty {
            // X 轴是类别轴，标签按天全画会叠在一起；抽稀到最多 4 个刻度
            let step = max(1, daily.count / 4)
            let ticks = stride(from: 0, to: daily.count, by: step).map { daily[$0].day }
            SectionCard {
                CardTitle(text: "每日消费", trailing: "\(daily.count) 天有消费")
                Spacer().frame(height: 10)
                Chart(daily, id: \.day) { d in
                    BarMark(x: .value("日期", d.day), y: .value("金额", d.amount))
                        .foregroundStyle(pickedDay == nil || pickedDay == d.day ? pal.accent : pal.accent.opacity(0.35))
                        .cornerRadius(3)
                }
                .chartXSelection(value: $pickedDay)
                .chartYAxis {
                    AxisMarks(position: .leading) { v in
                        AxisGridLine()
                        AxisValueLabel {
                            if let n = v.as(Double.self) { Text(String(format: "%.0f", n)) }
                        }
                    }
                }
                .chartXAxis {
                    AxisMarks(values: ticks) { v in
                        AxisValueLabel {
                            if let s = v.as(String.self) { Text(String(s.suffix(5))) }
                        }
                    }
                }
                .chartXScale(range: .plotDimension(startPadding: 18, endPadding: 14))
                .frame(height: 170)
                if let r = TradeStat.range(spends) {
                    Spacer().frame(height: 6)
                    Text("有消费的日期：\(r.0) ~ \(r.1)　·　点柱子看当天明细")
                        .font(.system(size: 11)).foregroundStyle(pal.inkFaint)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if let p = pickedDay {
                    let rows = spends.filter { TradeStat.day($0) == p }.sorted { $0.date > $1.date }
                    Spacer().frame(height: 8)
                    ThinDivider()
                    Spacer().frame(height: 8)
                    HStack {
                        Text(p).font(.system(size: 13, weight: .medium)).foregroundStyle(pal.ink)
                        Spacer()
                        Text(String(format: "%.2f 元 · %d 笔", TradeStat.sum(rows), rows.count))
                            .font(.system(size: 12)).foregroundStyle(pal.inkSub)
                    }
                    ForEach(Array(rows.prefix(8).enumerated()), id: \.offset) { _, t in
                        HStack {
                            Text(TradeStat.name(t)).font(.system(size: 12))
                                .foregroundStyle(pal.ink).lineLimit(1)
                            Spacer()
                            Text(String(format: "%.2f", TradeStat.amt(t)))
                                .font(.system(size: 12, weight: .medium)).foregroundStyle(pal.ink)
                        }
                        .padding(.vertical, 3)
                    }
                }
            }
        }

        let hours = TradeStat.byHour(spends)
        if !hours.isEmpty {
            SectionCard {
                CardTitle(text: "消费时段",
                          trailing: "高峰 \(hours.max(by: { $0.amount < $1.amount })?.hour ?? 0) 点")
                Spacer().frame(height: 10)
                Chart(hours, id: \.hour) { h in
                    BarMark(x: .value("时段", h.hour), y: .value("金额", h.amount))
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
                    AxisMarks(values: .automatic(desiredCount: 6)) { v in
                        AxisValueLabel {
                            if let h = v.as(Int.self) { Text("\(h)") }
                        }
                    }
                }
                .chartXScale(range: .plotDimension(startPadding: 18, endPadding: 14))
                .frame(height: 150)
            }
        }

        let merchants = TradeStat.byMerchant(spends)
        if !merchants.isEmpty {
            SectionCard {
                CardTitle(text: "商户排行", trailing: "共 \(merchants.count) 家")
                Spacer().frame(height: 6)
                ForEach(Array(merchants.prefix(10).enumerated()), id: \.offset) { i, m in
                    if i > 0 { ThinDivider() }
                    MerchantRow(rank: i + 1, m: m, total: total)
                }
            }
        }

        SectionCard {
            HStack {
                Text("全部流水").font(.system(size: 15, weight: .medium)).foregroundStyle(pal.ink)
                Spacer()
                Picker("", selection: $onlySpend) {
                    Text("只看消费").tag(true)
                    Text("全部").tag(false)
                }
                .pickerStyle(.segmented)
                .frame(width: 168)
            }
            Spacer().frame(height: 6)
            let rows = onlySpend ? spends : list
            if rows.isEmpty {
                EmptyBox(text: "没有记录")
            } else {
                ForEach(Array(rows.enumerated()), id: \.offset) { i, t in
                    if i > 0 { ThinDivider() }
                    TradeLine(t: t)
                }
            }
        }
    }
}

private struct MerchantRow: View {
    let rank: Int
    let m: TradeStat.Merchant
    let total: Double
    @Environment(\.pal) private var pal

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("\(rank)").font(.system(size: 12, weight: .medium))
                    .foregroundStyle(pal.inkFaint).frame(width: 20, alignment: .leading)
                Text(m.name).font(.system(size: 14)).foregroundStyle(pal.ink)
                    .lineLimit(1)
                Spacer()
                Text(String(format: "%.2f", m.amount))
                    .font(.system(size: 14, weight: .medium)).foregroundStyle(pal.ink)
                Text("\(m.count) 笔").font(.system(size: 11)).foregroundStyle(pal.inkFaint)
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Rectangle().fill(pal.divider)
                    Rectangle().fill(pal.accent)
                        .frame(width: g.size.width * (total > 0 ? CGFloat(m.amount / total) : 0))
                }
            }
            .frame(height: 3)
            .clipShape(Capsule())
        }
        .padding(.vertical, 8)
    }
}

private struct TradeLine: View {
    let t: Trade
    @Environment(\.pal) private var pal

    var body: some View {
        let v = TradeStat.amt(t)
        let spend = TradeStat.isSpend(t)
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(TradeStat.name(t)).font(.system(size: 14)).foregroundStyle(pal.ink)
                    if TradeStat.isBath(t) {
                        Text("洗澡").font(.system(size: 10)).foregroundStyle(pal.inkSub)
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(pal.divider)
                            .clipShape(Capsule())
                    }
                }
                Text(t.date).font(.system(size: 12)).foregroundStyle(pal.inkFaint)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text((spend ? "-" : "+") + String(format: "%.2f", abs(v)))
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(spend ? pal.ink : pal.ok)
        }
        .padding(.vertical, 10)
    }
}

/// 消费统计的纯计算。
/// 接口的 amt 是账户余额变动：**消费为负**（余额减少），**充值/补助为正**（余额增加）。
/// 洗澡走同一个一卡通账户，流水里也混在一起，这里从「消费」口径剔除，单独算。
enum TradeStat {
    struct Merchant { let name: String; let amount: Double; let count: Int }
    struct DayPoint { let day: String; let amount: Double }
    struct HourPoint { let hour: Int; let amount: Double; let count: Int }

    static func amt(_ t: Trade) -> Double { Double(t.amt) ?? 0 }
    static func isSpend(_ t: Trade) -> Bool { amt(t) < 0 }
    static func isIncome(_ t: Trade) -> Bool { amt(t) > 0 }

    static func isBath(_ t: Trade) -> Bool {
        let n = name(t)
        return n.contains("浴室") || n.contains("淋浴") || n.contains("洗浴") || n.contains("澡堂")
    }

    /// 消费（不含洗澡）
    static func spends(_ l: [Trade]) -> [Trade] { l.filter { isSpend($0) && !isBath($0) } }
    /// 洗澡消费
    static func baths(_ l: [Trade]) -> [Trade] { l.filter { isSpend($0) && isBath($0) } }
    /// 充值 / 补助
    static func incomes(_ l: [Trade]) -> [Trade] { l.filter { isIncome($0) } }

    static func sum(_ l: [Trade]) -> Double { l.reduce(0) { $0 + abs(amt($1)) } }
    static func max(_ l: [Trade]) -> Double { l.map { abs(amt($0)) }.max() ?? 0 }

    static func name(_ t: Trade) -> String {
        if !t.merchantName.isEmpty { return t.merchantName }
        return t.summary.isEmpty ? "未知商户" : t.summary
    }

    static func day(_ t: Trade) -> String { String(t.date.prefix(10)) }

    /// 实际有数据的最早 / 最晚日期
    static func range(_ l: [Trade]) -> (String, String)? {
        let ds = l.map { String($0.date.prefix(10)) }.filter { $0.count == 10 }
        guard let a = ds.min(), let b = ds.max() else { return nil }
        return (a, b)
    }

    /// "2026-12-08 11:59:44" -> 11
    static func hour(_ t: Trade) -> Int? {
        let s = t.date
        guard s.count >= 13 else { return nil }
        let i = s.index(s.startIndex, offsetBy: 11)
        return Int(s[i..<s.index(i, offsetBy: 2)])
    }

    static func byDay(_ l: [Trade]) -> [DayPoint] {
        var map: [String: Double] = [:]
        for t in l { map[day(t), default: 0] += abs(amt(t)) }
        return map.keys.sorted().map { DayPoint(day: $0, amount: map[$0] ?? 0) }
    }

    static func byHour(_ l: [Trade]) -> [HourPoint] {
        var sums: [Int: Double] = [:]
        var counts: [Int: Int] = [:]
        for t in l {
            guard let h = hour(t) else { continue }
            sums[h, default: 0] += abs(amt(t))
            counts[h, default: 0] += 1
        }
        return sums.keys.sorted().map {
            HourPoint(hour: $0, amount: sums[$0] ?? 0, count: counts[$0] ?? 0)
        }
    }

    static func byMerchant(_ l: [Trade]) -> [Merchant] {
        var map: [String: (Double, Int)] = [:]
        for t in l {
            let k = name(t)
            let cur = map[k] ?? (0, 0)
            map[k] = (cur.0 + abs(amt(t)), cur.1 + 1)
        }
        return map.map { Merchant(name: $0.key, amount: $0.value.0, count: $0.value.1) }
            .sorted { $0.amount > $1.amount }
    }
}
