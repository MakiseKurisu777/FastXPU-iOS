import SwiftUI
import Charts

struct BathStatsScreen: View {
    @ObservedObject var vm: AppViewModel
    @Environment(\.pal) private var pal
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var selectedMonth: String?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                switch vm.bathRecords {
                case .ok(let months):
                    let records = BathStat.flat(months)
                    BathWeekCard(phase: vm.bathRecords, asOf: vm.bathRecordsAsOf, retry: vm.loadBathRecords)
                    SectionCard {
                        VStack(alignment: .leading, spacing: 14) {
                            CardTitle(text: "洗浴概览")
                            BathMetrics(records: records, totals: true)
                            if !records.isEmpty {
                                Divider()
                                LabeledContent("平均每次花费", value: "¥" + TradeStat.yuan(BathStat.sum(records) / Double(records.count)))
                                let times = records.compactMap(BathStat.seconds)
                                if !times.isEmpty { LabeledContent("平均每次时长", value: BathStat.duration(times.reduce(0, +) / times.count)) }
                            }
                        }
                    }
                    let points = BathStat.byMonth(months)
                    if !points.isEmpty { monthlyChart(points) }
                    if records.isEmpty { EmptyBox(text: "暂无洗浴记录", icon: "drop") }
                    ForEach(months.filter { !$0.details.isEmpty }, id: \.month) { month in
                        SectionCard {
                            CardTitle(text: BathStat.monthLabel(month.month), trailing: "\(month.details.count) 次")
                            ForEach(Array(BathStat.sorted(month.details).enumerated()), id: \.offset) { _, record in
                                Divider().padding(.vertical, 8)
                                BathRecordRow(record: record)
                            }
                        }
                    }
                case .idle, .loading: ProgressView("正在读取洗浴记录…")
                case .err(let message): ErrorBox(message: message, onRetry: vm.loadBathRecords)
                }
            }.screenContent()
        }
        .background(pal.bg.ignoresSafeArea())
        .navigationTitle("用水统计")
        .toolbar { ToolbarItem(placement: .topBarTrailing) { RefreshNow { await vm.refreshBathRecords(manual: true) } } }
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await vm.refreshBathRecords(manual: true) }
        .task { if case .idle = vm.bathRecords { await vm.refreshBathRecords() } }
    }

    private func monthlyChart(_ points: [BathStat.MonthPoint]) -> some View {
        let ticks = chartTicks(points.map(\.month), limit: typeSize.isAccessibilitySize ? 3 : 4)
        let shown = points.first { $0.month == selectedMonth } ?? points.last
        return SectionCard {
            CardTitle(text: "每月花费")
            VStack(alignment: .leading, spacing: 12) {
                if let shown {
                    LabeledContent {
                        Text(TradeStat.yuan(shown.amount) + " 元")
                            .font(.title3.weight(.semibold)).monospacedDigit()
                    } label: {
                        Text(BathStat.monthLabel(shown.month))
                            .font(.subheadline)
                    }
                }

                Chart(points, id: \.month) { point in
                    BarMark(x: .value("月份", point.month), y: .value("花费（元）", point.amount))
                        .foregroundStyle(shown?.month == point.month ? pal.accent : pal.accent.opacity(0.42))
                        .cornerRadius(5)
                        .accessibilityLabel(BathStat.monthLabel(point.month))
                        .accessibilityValue(TradeStat.yuan(point.amount) + " 元")
                }
                .chartXSelection(value: Binding<String?>(get: { selectedMonth }, set: { if let key = $0 { selectedMonth = key } }))
                .sensoryFeedback(.selection, trigger: selectedMonth)
                .chartXAxis {
                    AxisMarks(values: ticks) { value in
                        if let month = value.as(String.self) {
                            AxisValueLabel { Text(BathStat.axisLabel(month)).font(.caption2) }
                        }
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) {
                        AxisGridLine()
                        AxisValueLabel()
                    }
                }
                .frame(height: 160)
            }
            .padding(.vertical, 6)
        }
    }
}

struct BathWeekCard: View {
    let phase: Ui<[BathMonth]>
    let asOf: Date?
    let retry: () -> Void

    var body: some View {
        TimelineView(.everyMinute) { context in
            let week = CampusDate.Week(containing: context.date)
            SectionCard {
                VStack(alignment: .leading, spacing: 10) {
                    CardTitle(text: "本周洗浴用水统计", trailing: week.title)
                    switch phase {
                    case .ok(let months):
                        let records = BathStat.flat(months)
                        let through = asOf ?? context.date
                        if through >= week.start {
                            BathMetrics(records: BathStat.thisWeek(records, on: context.date))
                        } else {
                            Button("刷新本周记录", action: retry)
                        }
                        if CampusDate.key(through) < CampusDate.key(context.date) {
                            Text("记录截至 \(CampusDate.short(through))")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        if let last = records.first {
                            Divider()
                            LabeledContent {
                                Text(BathStat.seconds(last).map(BathStat.duration) ?? "暂无时长")
                                    .font(.subheadline.weight(.semibold))
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("最近一次洗浴").font(.subheadline)
                                    let time = BathStat.timestamp(last)
                                    if !time.isEmpty {
                                        Text(String(time.prefix(16))).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    case .idle, .loading:
                        ProgressView("正在读取洗浴记录…").font(.subheadline)
                    case .err(let message):
                        Text(message).font(.footnote).foregroundStyle(.secondary)
                        Button("重试", action: retry)
                    }
                }
            }
        }
    }
}

struct BathMetrics: View {
    let records: [BathDetail]
    var totals = false

    var body: some View {
        let seconds = records.compactMap(BathStat.seconds)
        MetricRow {
            Stat(label: totals ? "总花费" : "花费", value: TradeStat.yuan(BathStat.sum(records)), unit: "元")
            Stat(label: totals ? "总次数" : "洗浴次数", value: "\(records.count)", unit: "次")
            Stat(label: totals ? "总时长" : "洗浴时长",
                 value: seconds.isEmpty && !records.isEmpty ? "—" : BathStat.duration(seconds.reduce(0, +)))
        }
    }
}

private struct BathRecordRow: View {
    let record: BathDetail

    var body: some View {
        LabeledContent {
            Text(TradeStat.yuan(BathStat.amount(record)) + " 元").monospacedDigit()
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Label(String(BathStat.timestamp(record).prefix(16)), systemImage: "drop.fill").font(.subheadline.weight(.medium))
                if let seconds = BathStat.seconds(record) {
                    Text(BathStat.duration(seconds)).font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 4)
    }
}

enum BathStat {
    struct MonthPoint { let month: String; let amount: Double }

    static func amount(_ record: BathDetail) -> Double { Double(record.usedAmount) / 100 }
    static func sum(_ records: [BathDetail]) -> Double { records.reduce(0) { $0 + amount($1) } }

    static func timestamp(_ record: BathDetail) -> String {
        for raw in [record.startTime, record.accTime, record.endTime] {
            if let date = CampusDate.parseDay(raw) {
                return CampusDate.key(date) + raw.dropFirst(10).replacingOccurrences(of: "T", with: " ")
            }
        }
        return ""
    }

    static func sorted(_ records: [BathDetail]) -> [BathDetail] {
        records.sorted { timestamp($0) > timestamp($1) }
    }

    static func flat(_ months: [BathMonth]) -> [BathDetail] {
        sorted(months.flatMap(\.details))
    }

    static func thisWeek(_ records: [BathDetail], on date: Date) -> [BathDetail] {
        let week = CampusDate.Week(containing: date)
        let today = CampusDate.key(date)
        return records.filter {
            let day = String(timestamp($0).prefix(10))
            return week.days.contains(day) && day <= today
        }
    }

    static func seconds(_ record: BathDetail) -> Int? {
        if record.usedTime > 0 { return record.usedTime }
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.timeZone = CampusDate.timeZone
        parser.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let start = record.startTime.replacingOccurrences(of: "T", with: " ")
        let end = record.endTime.replacingOccurrences(of: "T", with: " ")
        guard let a = parser.date(from: start), let b = parser.date(from: end), b > a else { return nil }
        return Int(b.timeIntervalSince(a))
    }

    static func duration(_ seconds: Int) -> String {
        if seconds == 0 { return "0 分钟" }
        let hours = seconds / 3600
        let minutes = (seconds % 3600) / 60
        if hours > 0 { return "\(hours) 小时 \(minutes) 分" }
        return "\(minutes) 分 \(seconds % 60) 秒"
    }

    static func byMonth(_ months: [BathMonth]) -> [MonthPoint] {
        months.filter { CampusDate.parseDay($0.month + "-01") != nil }
            .sorted { $0.month < $1.month }
            .map { MonthPoint(month: $0.month, amount: Double($0.totalAmount) / 100) }
    }

    static func monthLabel(_ key: String) -> String {
        guard let month = CampusDate.parseDay(key + "-01") else { return key }
        let parts = CampusDate.calendar.dateComponents([.year, .month], from: month)
        return "\(parts.year ?? 0) 年 \(parts.month ?? 0) 月"
    }

    static func axisLabel(_ key: String) -> String {
        guard let month = CampusDate.parseDay(key + "-01") else { return key }
        return "\(CampusDate.calendar.component(.month, from: month))月"
    }
}
