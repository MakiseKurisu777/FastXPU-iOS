import SwiftUI
import Charts

struct TradeStatsScreen: View {
    @ObservedObject var vm: AppViewModel
    @Environment(\.pal) private var pal
    @State private var days = 0
    @State private var pickedDay: String?
    @State private var showAll = false
    @State private var onlySpend = true
    @State private var summary: SpendingSummary?

    private struct Input: Equatable {
        let day: String
        let range: Int
        let rows: [Trade]
    }

    var body: some View {
        TimelineView(.everyMinute) { context in
            let today = CampusDate.key(context.date)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    TradePeriodCard(phase: vm.recentTradesDay == today ? vm.recentTrades : .loading,
                                    date: context.date, retry: refresh)
                    switch vm.trades {
                    case .ok(let ledger):
                        if let summary {
                            overview(summary, complete: ledger.isComplete)
                            if !summary.rows.isEmpty {
                                daily(summary)
                                if !summary.food.isEmpty { meals(summary.food) }
                                ranking(summary)
                            }
                            transactions(summary)
                        } else { ProgressView("正在汇总流水…") }
                    case .idle, .loading: ProgressView("正在读取历史流水…")
                    case .err(let message): ErrorBox(message: message, onRetry: refresh)
                    }
                }.screenContent()
            }
            .background(pal.bg.ignoresSafeArea())
            .task(id: Input(day: today, range: days, rows: vm.trades.value?.rows ?? [])) {
                guard let ledger = vm.trades.value else { summary = nil; return }
                let date = context.date, range = days
                let value = await Task.detached(priority: .userInitiated) {
                    SpendingSummary(ledger.rows, days: range, now: date)
                }.value
                if !Task.isCancelled { summary = value }
            }
            .task(id: today) {
                if vm.recentTradesDay != today || vm.trades.value == nil { await vm.loadTradeStatistics() }
            }
        }
        .navigationTitle("消费")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { RefreshNow { await reload() } } }
        .refreshable { await reload() }
        .onChange(of: days) { pickedDay = nil; showAll = false }
        .sensoryFeedback(.selection, trigger: days)
    }

    private func refresh() { Task { await reload() } }
    private func reload() async {
        await vm.loadTradeStatistics()
        let complete = vm.trades.value?.isComplete == true
        ToastCenter.shared.show(complete ? .ok : .info, complete ? "流水已更新" : "流水未完全更新")
    }
    private func money(_ amount: Double) -> String { "¥" + TradeStat.yuan(amount) }

    private func overview(_ data: SpendingSummary, complete: Bool) -> some View {
        SectionCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("消费概览").font(.headline)
                    Spacer()
                    Picker("历史范围", selection: $days) {
                        ForEach(TradeRange.options, id: \.self) { Text(TradeRange.label($0)).tag($0) }
                    }.pickerStyle(.menu).labelsHidden()
                }
                MetricRow {
                    Stat(label: "消费总额", value: money(data.total))
                    Stat(label: "消费笔数", value: "\(data.rows.count)")
                    Stat(label: "平均每笔", value: data.rows.isEmpty ? "—" : money(data.total / Double(data.rows.count)))
                }
                if !complete { Label("仅显示已取得的流水", systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(pal.warn) }
            }
        }
    }

    private func daily(_ data: SpendingSummary) -> some View {
        let points = data.days
        let selected = points.first { $0.day == pickedDay } ?? points.last
        return SectionCard {
            CardTitle(text: "每日消费", trailing: "点选日期查看明细")
            VStack(spacing: 14) {
                Chart(points, id: \.day) { point in
                    BarMark(x: .value("日期", point.day), y: .value("金额", point.amount))
                        .foregroundStyle(pickedDay == nil || pickedDay == point.day ? pal.accent : pal.accent.opacity(0.3))
                        .cornerRadius(3)
                }
                .chartXSelection(value: Binding<String?>(get: { pickedDay }, set: { if let day = $0 { pickedDay = day } }))
                .chartXAxis {
                    AxisMarks(values: chartTicks(points.map(\.day), limit: 4)) { v in
                        if let key = v.as(String.self) { AxisValueLabel { Text(TradeStat.dayLabel(key)).font(.caption2).fixedSize() } }
                    }
                }
                .chartXScale(range: .plotDimension(startPadding: 20, endPadding: 20))
                .frame(height: 164)
                if let selected {
                    let entries = data.rows.filter { TradeStat.day($0) == selected.day }
                    NavigationLink {
                        LedgerList(rows: entries, title: selected.day)
                    } label: {
                        LabeledContent(TradeStat.dayLabel(selected.day) + " · \(entries.count) 笔", value: money(selected.amount))
                    }.foregroundStyle(pal.accent).pressable()
                }
            }.padding(.vertical, 10)
        }
    }

    private func meals(_ rows: [Trade]) -> some View {
        let parts = Dictionary(grouping: rows, by: SpendingSummary.meal)
        let names = ["早餐","午餐","晚餐","其他时段","时间未知"].filter { parts[$0] != nil }
        let total = TradeStat.sum(rows)
        return SectionCard {
            CardTitle(text: "食堂餐次", trailing: "按交易时间估算")
            ForEach(names, id: \.self) { name in
                let entries = parts[name] ?? []
                let amount = TradeStat.sum(entries)
                Divider().padding(.vertical, 5)
                NavigationLink { LedgerList(rows: entries, title: name) } label: {
                    HStack {
                        Text(name)
                        Spacer()
                        Text(money(amount)).monospacedDigit()
                        Text(amount / max(total, 0.01), format: .percent.precision(.fractionLength(1)))
                            .font(.footnote).foregroundStyle(.secondary)
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                    }.frame(minHeight: 44).contentShape(Rectangle())
                }.foregroundStyle(pal.ink).pressable()
            }
        }
    }

    private func ranking(_ data: SpendingSummary) -> some View {
        let items = data.merchants
        return SectionCard {
            CardTitle(text: "商户排行")
            ForEach(showAll ? items : Array(items.prefix(5)), id: \.name) { item in
                Divider().padding(.vertical, 12)
                NavigationLink {
                    LedgerList(rows: data.rows.filter { TradeStat.name($0) == item.name }, title: item.name)
                } label: {
                    VStack(alignment: .leading, spacing: 8) {
                        LabeledContent(item.name, value: money(item.amount)).font(.subheadline.weight(.medium))
                        ProgressView(value: item.amount / max(items.first?.amount ?? 1, 0.01))
                        Text("\(item.count) 笔 · 平均 " + money(item.amount / Double(item.count)))
                            .font(.caption).foregroundStyle(.secondary)
                    }.contentShape(Rectangle())
                }.pressable().foregroundStyle(pal.ink)
            }
            if items.count > 5 {
                Button(showAll ? "收起排行" : "查看全部商户") { showAll.toggle() }
                    .frame(minHeight: 44).padding(.top, 6)
            }
        }
    }

    private func transactions(_ data: SpendingSummary) -> some View {
        let rows = onlySpend ? data.rows : data.raw
        return SectionCard {
            HStack {
                NavigationLink { LedgerList(rows: data.raw, title: "历史流水", allowAll: true) } label: {
                    Label("流水明细", systemImage: "magnifyingglass").font(.headline)
                }.pressable()
                Spacer()
                Picker("流水类型", selection: $onlySpend) {
                    Text("只看消费").tag(true)
                    Text("全部流水").tag(false)
                }.pickerStyle(.menu).labelsHidden()
            }
            if rows.isEmpty { Text("暂无流水").foregroundStyle(.secondary) }
            LazyVStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    if index > 0 { Divider() }
                    TradeLine(trade: row).padding(.vertical, 9)
                }
            }
        }
    }
}

private struct LedgerList: View {
    let rows: [Trade]
    let title: String
    var allowAll = false
    @State private var all = false
    @State private var query = ""
    @State private var days = 0
    var body: some View {
        let start = TradeRange.start(days, now: .now)
        let visible = (all ? rows : TradeStat.spends(rows)).filter {
            (days == 0 || TradeStat.day($0) >= start) &&
            (query.isEmpty || TradeStat.name($0).localizedCaseInsensitiveContains(query) || $0.date.contains(query))
        }
        List {
            if allowAll {
                Picker("类型", selection: $all) {
                    Text("消费").tag(false)
                    Text("全部流水").tag(true)
                }.pickerStyle(.segmented)
                if title == "历史流水" {
                    Picker("范围", selection: $days) {
                        ForEach(TradeRange.options, id: \.self) { Text(TradeRange.label($0)).tag($0) }
                    }
                }
            }
            Section("\(visible.count) 笔 · 支出 ¥\(TradeStat.yuan(TradeStat.sum(TradeStat.spends(visible))))") {
                ForEach(Array(visible.enumerated()), id: \.offset) { _, trade in TradeLine(trade: trade) }
                if visible.isEmpty { Text("没有匹配的流水").foregroundStyle(.secondary) }
            }
        }.campusList().navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: "商户或日期")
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

struct SpendingSummary {
    let rows: [Trade]
    let raw: [Trade]
    let total: Double
    let food: [Trade]
    let days: [TradeStat.DayPoint]
    let merchants: [TradeStat.Merchant]

    init(_ history: [Trade], days range: Int, now: Date) {
        let interval = TradeRange.start(range, now: now)...CampusDate.key(now)
        raw = history.filter { interval.contains(TradeStat.day($0)) }
        let selected = TradeStat.spends(raw)
        rows = selected
        total = TradeStat.sum(selected)
        food = selected.filter(Self.isDining)
        days = TradeStat.byDay(selected)
        merchants = TradeStat.byMerchant(selected)
    }

    static func isDining(_ trade: Trade) -> Bool {
        let name = trade.merchantName + " " + trade.summary
        if ["超市","便利店","水电","洗衣"].contains(where: name.contains) { return false }
        return ["食堂","餐厅","餐饮","餐馆","饭堂","餐铺","档口","餐楼"].contains(where: name.contains)
    }

    static func meal(_ trade: Trade) -> String {
        let time = trade.date.dropFirst(10).drop(while: { $0 == " " || $0 == "T" })
        guard let part = time.split(separator: ":").first, time.contains(":"), let hour = Int(part), (0..<24).contains(hour) else { return "时间未知" }
        switch hour {
        case 5..<10: return "早餐"
        case 10..<15: return "午餐"
        case 17..<21: return "晚餐"
        default: return "其他时段"
        }
    }

}
