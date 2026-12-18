import SwiftUI
import WidgetKit

private struct ShortcutEntry: TimelineEntry { let date = Date() }
private struct Shortcuts: TimelineProvider {
    func placeholder(in context: Context) -> ShortcutEntry { ShortcutEntry() }
    func getSnapshot(in context: Context, completion: @escaping (ShortcutEntry) -> Void) { completion(ShortcutEntry()) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<ShortcutEntry>) -> Void) {
        completion(Timeline(entries: [ShortcutEntry()], policy: .never))
    }
}

private struct PayButton: View {
    @Environment(\.widgetFamily) var family
    var body: some View {
        Group {
            switch family {
            case .accessoryCircular:
                ZStack { AccessoryWidgetBackground(); Image(systemName: "qrcode").font(.title) }
            case .accessoryInline: Label("打开付款码", systemImage: "qrcode")
            case .accessoryRectangular:
                Label("校园付款码", systemImage: "qrcode").font(.headline)
            default:
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Image(systemName: "qrcode").font(.system(size: 38, weight: .medium))
                        Spacer()
                        Image(systemName: "arrow.up.right").font(.headline).opacity(0.75)
                    }
                    Spacer()
                    Text("付款码").font(.title2.bold())
                    Text("FastXPU · 校园卡").font(.caption2).opacity(0.88)
                }.foregroundStyle(.white)
            }
        }.widgetURL(CampusRoute.pay.url)
            .containerBackground(for: .widget) {
                LinearGradient(colors: [Color(red: 0.04, green: 0.48, blue: 0.47), Color(red: 0.03, green: 0.21, blue: 0.32)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            }
    }
}

struct PayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "FastXPU.pay", provider: Shortcuts()) { _ in PayButton() }
            .configurationDisplayName("校园付款码").description("轻点打开付款页，不在组件中展示支付凭证。")
            .supportedFamilies([.systemSmall, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

private struct ShortcutsPanel: View {
    func button(_ route: CampusRoute, _ label: String, _ icon: String, _ tint: Color) -> some View {
        Link(destination: route.url) {
            VStack(spacing: 9) {
                Image(systemName: icon).font(.system(size: 23, weight: .medium))
                    .frame(width: 50, height: 50).background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 16))
                    .foregroundStyle(tint)
                Text(label).font(.caption.bold()).lineLimit(1).minimumScaleFactor(0.7)
            }.frame(maxWidth: .infinity)
        }
    }
    var body: some View {
        HStack(spacing: 4) {
            button(.pay, "付款码", "qrcode", .teal)
            button(.schedule, "课表", "calendar", .blue)
            button(.sign, "签到", "checkmark.circle", .orange)
            button(.exams, "考试", "pencil.and.list.clipboard", .purple)
        }.containerBackground(.background, for: .widget)
    }
}

struct ShortcutsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "FastXPU.shortcuts", provider: Shortcuts()) { _ in ShortcutsPanel() }
            .configurationDisplayName("校园快捷入口").description("付款、课表、签到和考试。")
            .supportedFamilies([.systemMedium])
    }
}

private enum LessonMode { case today, tomorrow, next, countdown }

private struct LessonSummary: View {
    let entry: LessonEntry
    let mode: LessonMode
    @Environment(\.widgetFamily) var family
    var desktop: Bool { family == .systemSmall || family == .systemMedium }
    var date: Date { CampusDate.addingDays(mode == .tomorrow ? 1 : 0, to: entry.date) }
    var body: some View {
        Group {
            if let plan = entry.schedule, (1...plan.lastWeek).contains(plan.week(date)) {
                let rows = plan.courses(date).filter { $0.day == CampusDate.weekdayIndex(date) }
                let upcoming = rows.filter { (plan.range($0, on: date)?.upperBound ?? .distantFuture) > entry.date }
                if mode == .today || mode == .tomorrow {
                    agenda(plan, rows, upcoming)
                } else if let item = upcoming.first {
                    lesson(plan, item)
                } else { Text(rows.isEmpty ? "今天没有课" : "今天的课已结束") }
            } else { Text("打开课表同步") }
        }.privacySensitive().widgetURL(CampusRoute.schedule.url)
            .containerBackground(for: .widget) {
                LinearGradient(colors: [Color.indigo.opacity(0.16), Color.teal.opacity(0.05)], startPoint: .topLeading, endPoint: .bottomTrailing)
            }
    }

    func agenda(_ plan: Schedule, _ rows: [Schedule.Block], _ upcoming: [Schedule.Block]) -> some View {
        let label = mode == .tomorrow ? "明日" : "今日"
        let heading = "\(label) \(rows.count) 门"
        let first = upcoming.first
        return Group {
            if family == .accessoryInline {
                Text(heading + (first.map { " · " + $0.name } ?? ""))
            } else if family == .accessoryCircular {
                VStack(spacing: 0) { Text(label).font(.caption2); Text("\(rows.count)").font(.title2.bold()) }
            } else {
                VStack(alignment: .leading, spacing: desktop ? 6 : 2) {
                    Text(heading).font(.caption.bold()).foregroundStyle(.secondary)
                    if upcoming.isEmpty { Text(rows.isEmpty ? "\(label)无课" : "今日已结课").font(.headline) }
                    ForEach(Array(upcoming.prefix(desktop ? 3 : 2)), id: \.self) { row in
                        HStack(spacing: 5) {
                            Text(plan.bells[row.first].map { Schedule.Bell.clock($0.start) } ?? row.units)
                                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            Text(row.name).font(.caption.bold())
                            if family == .systemMedium { Spacer(); Text(row.room).font(.caption) }
                        }.lineLimit(1).minimumScaleFactor(0.75)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    @ViewBuilder func lesson(_ plan: Schedule, _ row: Schedule.Block) -> some View {
        let span = plan.range(row, on: date)
        let live = span?.contains(date) == true
        let label = span == nil ? row.units : live ? "距下课" : "距上课"
        let target = live ? span?.upperBound : span?.lowerBound
        let clock = plan.bells[row.first].map { Schedule.Bell.clock($0.start) } ?? row.units
        if family == .accessoryInline {
            if mode == .countdown, let target { Text("\(label) \(target, style: .timer)") }
            else { Text("\(clock) · \(row.name) \(row.room)") }
        } else if family == .accessoryCircular {
            if let span, live {
                Gauge(value: entry.date.timeIntervalSince(span.lowerBound)/span.upperBound.timeIntervalSince(span.lowerBound)) {
                    Image(systemName: "book")
                } currentValueLabel: { Text("\(row.first)节") }.gaugeStyle(.accessoryCircular)
            } else { Text(clock).font(.caption.bold()).minimumScaleFactor(0.7) }
        } else {
            VStack(alignment: .leading, spacing: desktop ? 6 : 1) {
                if mode == .countdown, let target {
                    Text(label).font(.caption.bold()).foregroundStyle(.secondary)
                    Text(timerInterval: entry.date...target, countsDown: true)
                        .font(desktop ? .title.bold() : .headline).monospacedDigit()
                } else { Text((live ? "正在上课 · " : "下一节 · ") + clock).font(.caption.bold()) }
                Text(row.name).font(.subheadline.bold()).lineLimit(1)
                if desktop || mode != .countdown { Text(row.room).font(.caption2).lineLimit(1) }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct TomorrowWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "FastXPU.tomorrow", provider: Provider()) { LessonSummary(entry: $0, mode: .tomorrow) }
            .configurationDisplayName("明日课程").description("提前看明天的安排。")
            .supportedFamilies([.systemSmall,.systemMedium,.accessoryInline,.accessoryRectangular,.accessoryCircular])
    }
}
struct CountdownWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "FastXPU.countdown", provider: Provider()) { LessonSummary(entry: $0, mode: .countdown) }
            .configurationDisplayName("上下课倒计时").description("上课前倒数，开课后显示距离下课的时间。")
            .supportedFamilies([.systemSmall,.systemMedium,.accessoryRectangular,.accessoryInline])
    }
}
struct LockTodayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "FastXPU.lockToday", provider: Provider()) { LessonSummary(entry: $0, mode: .today) }
            .configurationDisplayName("今日课程").description("今天的课程数量和接下来的安排。")
            .supportedFamilies([.accessoryInline,.accessoryRectangular,.accessoryCircular])
    }
}
struct LockNextWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "FastXPU.lockNext", provider: Provider()) { LessonSummary(entry: $0, mode: .next) }
            .configurationDisplayName("下一节课").description("上课时间、课程和教室。")
            .supportedFamilies([.accessoryInline,.accessoryRectangular,.accessoryCircular])
    }
}
