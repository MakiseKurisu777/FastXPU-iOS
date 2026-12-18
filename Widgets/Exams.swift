import SwiftUI
import WidgetKit

private struct TestEntry: TimelineEntry {
    let date: Date
    let exams: [ExamWindow]?
}
private struct TestsProvider: TimelineProvider {
    func placeholder(in context: Context) -> TestEntry {
        let date = CampusDate.addingDays(3, to: .now)
        return TestEntry(date: .now, exams: [ExamWindow(title: "高等数学", text: CampusDate.key(date) + " 09:00–11:00")!])
    }
    func getSnapshot(in context: Context, completion: @escaping (TestEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : TestEntry(date: .now, exams: ExamWindow.read()))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<TestEntry>) -> Void) {
        let now = Date()
        let midnight = CampusDate.addingDays(1, to: CampusDate.calendar.startOfDay(for: now))
        let items = ExamWindow.read()
        var dates: Set<Date> = [now, midnight]
        for item in items ?? [] {
            for stamp in [item.start, item.end].compactMap({ $0 }) where stamp > now && stamp < midnight { dates.insert(stamp) }
        }
        completion(Timeline(entries: dates.sorted().map { TestEntry(date: $0, exams: items) }, policy: .after(midnight)))
    }
}

private struct ExamCard: View {
    let entry: TestEntry
    @Environment(\.widgetFamily) var family
    var body: some View {
        Group {
            if let item = entry.exams?.first(where: { $0.end > entry.date }) {
                let days = CampusDate.calendar.dateComponents([.day], from: CampusDate.calendar.startOfDay(for: entry.date), to: item.day).day ?? 0
                let label = days > 0 ? "距考试 \(days) 天" : "今日考试"
                let time = item.start.map { Schedule.Bell.clock(Int($0.timeIntervalSince(item.day)) / 60) } ?? ""
                switch family {
                case .accessoryCircular:
                    VStack(spacing: 0) { Text("考试").font(.caption2); Text(days == 0 ? "今天" : "\(days)天").font(.headline) }
                case .accessoryInline: Text(label + " · " + item.title)
                default:
                    let compact = family == .accessoryRectangular
                    VStack(alignment: .leading, spacing: compact ? 1 : 7) {
                        Label(label, systemImage: "calendar.badge.clock").font(.caption.bold()).foregroundStyle(.secondary)
                        Text(item.title).font(compact ? .headline : .title3.bold()).lineLimit(compact ? 1 : 2).minimumScaleFactor(0.75)
                        Text(CampusDate.short(item.day) + "  " + time).font(.caption.monospacedDigit())
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            } else { Text(entry.exams == nil ? "打开考试同步" : "暂无已排期考试") }
        }.privacySensitive().widgetURL(CampusRoute.exams.url)
            .containerBackground(for: .widget) { Color.orange.opacity(0.12) }
    }
}

struct ExamsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "FastXPU.exams", provider: TestsProvider()) { ExamCard(entry: $0) }
            .configurationDisplayName("考试倒计时").description("最近一场已排期考试的日期和科目。")
            .supportedFamilies([.systemSmall,.systemMedium,.accessoryCircular,.accessoryRectangular,.accessoryInline])
    }
}
