import SwiftUI
import Charts

struct TradeStatsScreen: View {
    @ObservedObject var vm: AppViewModel
    @Environment(\.pal) private var pal
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var days = 0
    @State private var onlySpend = true
    @State private var pickedDay: String?
    @State private var showAllMerchants = false

    var body: some View {
        TimelineView(.everyMinute) { context in
            let today = CampusDate.key(context.date)
            List {
                Section {
                    TradePeriodCard(phase: vm.recentTradesDay == today ? vm.recentTrades : .loading,
                                    date: context.date, retry: refresh)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }

                Section {
                    Picker("历史范围", selection: $days) {
                        ForEach(TradeRange.options, id: \.self) { Text(TradeRange.label($0)).tag($0) }
                    }
                    .pickerStyle(.menu)
                    switch vm.trades {
                    case .ok(let ledger):
                        let start = TradeRange.start(days, now: context.date)
                        let rows = ledger.rows.filter { (start...today).contains(TradeStat.day($0)) }
                        let spends = TradeStat.spends(rows)
                        overview(spends)
                        if !ledger.isComplete {
                            Label("当前只取得部分历史流水", systemImage: "info.circle")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    case .idle, .loading:
                        ProgressView("正在读取消费历史…")
                    case .err(let message):
                        Text(message).font(.footnote).foregroundStyle(.secondary)
                        Button("重新读取消费历史", action: refresh)
                    }
                } header: {
                    Text("消费概览")
                }

                if let ledger = vm.trades.value {
                    let start = TradeRange.start(days, now: context.date)
                    let rows = ledger.rows.filter { (start...today).contains(TradeStat.day($0)) }
                    let spends = TradeStat.spends(rows)
                    if !spends.isEmpty {
                        dailyChart(TradeStat.byDay(spends))
                        merchants(TradeStat.byMerchant(spends))
                    }
                    transactions(onlySpend ? spends : rows)
                }
            }
            .listStyle(.insetGrouped)
            .task(id: today) {
                if vm.recentTradesDay != today || vm.trades.value == nil { await vm.loadTradeStatistics() }
            }
        }
        .navigationTitle("消费统计")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await vm.loadTradeStatistics() }
        .onChange(of: days) {
            pickedDay = nil
            showAllMerchants = false
        }
    }

    private func refresh() { Task { await vm.loadTradeStatistics() } }

    private func overview(_ spends: [Trade]) -> some View {
        let total = TradeStat.sum(spends)
        return MetricRow {
            Stat(label: "消费总额", value: TradeStat.yuan(total), unit: "元")
            Stat(label: "消费笔数", value: "\(spends.count)", unit: "笔")
            Stat(label: "平均每笔", value: TradeStat.yuan(total / Double(max(1, spends.count))), unit: "元")
        }
        .padding(.vertical, 5)
    }

    private func dailyChart(_ points: [TradeStat.DayPoint]) -> some View {
        let ticks = chartTicks(points.map(\.day), limit: typeSize.isAccessibilitySize ? 3 : 4)
        return Section("每日消费") {
            VStack(alignment: .leading, spacing: 10) {
                if let selected = points.first(where: { $0.day == pickedDay }) {
                    LabeledContent(TradeStat.dayLabel(selected.day), value: TradeStat.yuan(selected.amount) + " 元")
                        .font(.subheadline)
                }
                Chart(points, id: \.day) { point in
                    BarMark(x: .value("日期", point.day), y: .value("消费（元）", point.amount))
                        .foregroundStyle(pickedDay == nil || pickedDay == point.day ? pal.accent : pal.accent.opacity(0.34))
                        .cornerRadius(2)
                        .accessibilityLabel(TradeStat.dayLabel(point.day))
                        .accessibilityValue(TradeStat.yuan(point.amount) + " 元")
                }
                .chartXSelection(value: $pickedDay)
                .chartXAxis {
                    AxisMarks(values: ticks) { value in
                        if let key = value.as(String.self) {
                            AxisValueLabel { Text(TradeStat.dayLabel(key)).font(.caption2) }
                        }
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) {
                        AxisGridLine()
                        AxisValueLabel()
                    }
                }
                .frame(height: 150)
            }
            .padding(.vertical, 8)
        }
    }

    private func merchants(_ merchants: [TradeStat.Merchant]) -> some View {
        Section("商户排行") {
            ForEach(showAllMerchants ? merchants : Array(merchants.prefix(5)), id: \.name) { item in
                LabeledContent {
                    VStack(alignment: .trailing, spacing: 3) {
                        Text(TradeStat.yuan(item.amount) + " 元").monospacedDigit()
                        Text("\(item.count) 笔").font(.caption).foregroundStyle(.secondary)
                    }
                } label: {
                    Text(item.name)
                }
            }
            if merchants.count > 5 {
                Button(showAllMerchants ? "收起排行" : "显示全部商户") { showAllMerchants.toggle() }
            }
        }
    }

    private func transactions(_ rows: [Trade]) -> some View {
        Section("流水明细") {
            Picker("显示", selection: $onlySpend) {
                Text("只看消费").tag(true)
                Text("全部流水").tag(false)
            }
            .pickerStyle(.menu)

            if rows.isEmpty {
                Text("所选范围暂无流水").foregroundStyle(.secondary)
            }
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                TradeLine(trade: row)
            }
        }
    }
}

struct TradePeriodCard: View {
    let phase: Ui<[Trade]>
    let date: Date
    let retry: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let week = CampusDate.Week(containing: date)
        SectionCard {
            switch phase {
            case .ok(let rows):
                let spends = TradeStat.spends(rows)
                let today = CampusDate.key(date)
                let daily = spends.filter { TradeStat.day($0) == today }
                let weekly = spends.filter { week.days.contains(TradeStat.day($0)) && TradeStat.day($0) <= today }
                if typeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 10) {
                        metric("今日消费", daily, CampusDate.short(date))
                        Divider()
                        metric("本周消费", weekly, week.title)
                    }
                } else {
                    HStack(alignment: .top, spacing: 14) {
                        metric("今日消费", daily, CampusDate.short(date))
                        Divider()
                        metric("本周消费", weekly, week.title)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
            case .idle, .loading:
                VStack(alignment: .leading, spacing: 8) {
                    CardTitle(text: "今日与本周消费")
                    ProgressView("正在读取流水…").font(.subheadline)
                }
            case .err(let message):
                VStack(alignment: .leading, spacing: 6) {
                    CardTitle(text: "今日与本周消费")
                    Text(message).font(.footnote).foregroundStyle(.secondary)
                    Button("重试", action: retry)
                }
            }
        }
    }

    private func metric(_ title: String, _ rows: [Trade], _ dateLabel: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.headline)
            Text("\(TradeStat.yuan(TradeStat.sum(rows))) 元")
                .font(.title2.weight(.semibold)).monospacedDigit()
            Text("\(dateLabel) · \(rows.count) 笔")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private struct TradeLine: View {
    let trade: Trade
    @Environment(\.pal) private var pal

    var body: some View {
        let amount = TradeStat.amt(trade)
        LabeledContent {
            Text((amount < 0 ? "−" : (amount > 0 ? "+" : "")) + TradeStat.yuan(abs(amount)))
                .monospacedDigit().foregroundStyle(amount > 0 ? pal.ok : pal.ink)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(TradeStat.name(trade)).font(.subheadline.weight(.medium))
                Text(trade.date).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 3)
    }
}

func chartTicks<T>(_ values: [T], limit: Int) -> [T] {
    guard values.count > limit, limit > 1 else { return values }
    return (0..<limit).map { values[$0 * (values.count - 1) / (limit - 1)] }
}

enum TradeStat {
    struct Merchant { let name: String; let amount: Double; let count: Int }
    struct DayPoint { let day: String; let amount: Double }

    static func yuan(_ amount: Double) -> String { String(format: "%.2f", amount) }
    static func amt(_ trade: Trade) -> Double { Double(trade.amt).flatMap { $0.isFinite ? $0 : nil } ?? 0 }

    static func spends(_ rows: [Trade]) -> [Trade] {
        rows.filter { trade in
            amt(trade) < 0 && ![trade.merchantName, trade.summary].contains { name in
                ["浴室", "淋浴", "洗浴", "澡堂"].contains { name.contains($0) }
            }
        }
    }

    static func sum(_ rows: [Trade]) -> Double { rows.reduce(0) { $0 + abs(amt($1)) } }

    static func name(_ trade: Trade) -> String {
        if !trade.merchantName.isEmpty { return trade.merchantName }
        return trade.summary.isEmpty ? "未知商户" : trade.summary
    }

    static func day(_ trade: Trade) -> String { CampusDate.parseDay(trade.date).map(CampusDate.key) ?? "" }
    static func dayLabel(_ day: String) -> String { CampusDate.parseDay(day).map(CampusDate.short) ?? day }

    static func byDay(_ rows: [Trade]) -> [DayPoint] {
        var amounts: [String: Double] = [:]
        for trade in rows {
            let date = day(trade)
            if !date.isEmpty { amounts[date, default: 0] += abs(amt(trade)) }
        }
        return amounts.sorted { $0.key < $1.key }.map { DayPoint(day: $0.key, amount: $0.value) }
    }

    static func byMerchant(_ rows: [Trade]) -> [Merchant] {
        Dictionary(grouping: rows, by: name)
            .map { Merchant(name: $0.key, amount: sum($0.value), count: $0.value.count) }
            .sorted { $0.amount == $1.amount ? $0.name < $1.name : $0.amount > $1.amount }
    }
}
