import SwiftUI
import WidgetKit
import AppIntents

struct LessonEntry: TimelineEntry {
    let date: Date
    let schedule: Schedule?
    var showWeekend = true
}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> LessonEntry { Self.sample() }

    static func sample() -> LessonEntry {
        let day = CampusDate.weekdayIndex(.now)
        let sample = Schedule(firstMonday: CampusDate.monday(containing: .now), lastWeek: 20, blocks: [
            .init(name: "大学英语", room: "A201", day: day, first: 1, last: 2, weeks: [1]),
            .init(name: "大学物理实验", room: "实验楼 302", day: day, first: 5, last: 6, weeks: [1]),
            .init(name: "高等数学", room: "B105", day: day % 5 + 1, first: 3, last: 4, weeks: [1])
        ], bells: [1:.init(start:480,end:530),2:.init(start:540,end:590),5:.init(start:840,end:890),6:.init(start:900,end:950)])
        return LessonEntry(date: .now, schedule: sample)
    }
    func getSnapshot(in context: Context, completion: @escaping (LessonEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : LessonEntry(date: .now, schedule: Schedule.read()))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<LessonEntry>) -> Void) {
        completion(Self.timeline(weekend: nil))
    }

    // nil 表示日程类组件，只有周视图需要按节次增加时间线。
    static func timeline(weekend: Bool?) -> Timeline<LessonEntry> {
        let now = Date()
        let value = Schedule.read()
        var dates = value?.changes(from: now) ?? [now]
        if weekend != nil, let value {
            let zero = CampusDate.calendar.startOfDay(for: now)
            var markers = Set(dates)
            for bell in value.bells.values {
                for minute in stride(from: bell.start, through: bell.end, by: 5) {
                    markers.insert(zero.addingTimeInterval(Double(minute * 60)))
                }
                markers.insert(zero.addingTimeInterval(Double(bell.end * 60)))
            }
            dates = markers.filter { $0 >= now }.sorted()
        }
        return Timeline(entries: dates.map { LessonEntry(date: $0, schedule: value, showWeekend: weekend ?? true) },
                            policy: .after(CampusDate.addingDays(1, to: CampusDate.calendar.startOfDay(for: now))))
    }
}

struct WeekSettings: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "本周课表"
    @Parameter(title: "显示周末", default: true)
    var showWeekend: Bool
}

private struct WeekProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> LessonEntry { Provider.sample() }

    func snapshot(for configuration: WeekSettings, in context: Context) async -> LessonEntry {
        var entry = context.isPreview ? Provider.sample() : LessonEntry(date: .now, schedule: Schedule.read())
        entry.showWeekend = configuration.showWeekend
        return entry
    }

    func timeline(for configuration: WeekSettings, in context: Context) async -> Timeline<LessonEntry> {
        Provider.timeline(weekend: configuration.showWeekend)
    }
}

private enum Style: String { case today, focus, week }

private struct ScheduleCard: View {
    let entry: LessonEntry
    let style: Style
    @Environment(\.widgetFamily) var family
    @Environment(\.colorScheme) var scheme
    var date: Date { entry.date }
    var day: Int { CampusDate.weekdayIndex(date) }
    var small: Bool { family == .systemSmall }
    let days = ["一","二","三","四","五","六","日"]
    var tint: Color { style == .focus ? .teal : .blue }
    func color(_ name: String) -> Color {
        let palette = [0x2965CE,0xB7471B,0x00786D,0x7951B9,0xB43461,0x356A91]
        let hex = palette[name.utf8.reduce(0) { ($0 * 31 + Int($1)) % palette.count }]
        return Color(red: Double(hex >> 16)/255, green: Double((hex >> 8) & 255)/255, blue: Double(hex & 255)/255)
    }

    var body: some View {
        Group {
            if let plan = entry.schedule, (1...plan.lastWeek).contains(plan.week(date)) {
                let rows = plan.courses(date)
                let today = rows.filter { $0.day == day }
                switch style {
                case .week: grid(plan, rows)
                case .today: list(plan, today)
                case .focus: focus(plan, today)
                }
            } else {
                empty(Schedule.file == nil ? "请检查共享签名" : "打开课表同步")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .containerBackground(for: .widget) {
            let base = scheme == .dark ? Color(white: 0.075) : .white
            LinearGradient(colors: [tint.opacity(style == .focus ? 0.24 : 0.07), base],
                           startPoint: .topLeading, endPoint: .bottomTrailing).background(base)
        }
        .widgetURL(URL(string: "fastxpu://schedule"))
    }

    func empty(_ title: String) -> some View {
        VStack(spacing: 7) {
            Image(systemName: "calendar").font(.title2).foregroundStyle(tint)
            Text(title).font(.subheadline.bold()).minimumScaleFactor(0.75)
            Text("FastXPU  ·  周" + days[day-1]).font(.caption2).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    func list(_ plan: Schedule, _ rows: [Schedule.Block]) -> some View {
        let limit = small ? 3 : family == .systemLarge ? 7 : 3
        let first = rows.firstIndex { (plan.range($0, on: date)?.upperBound ?? .distantFuture) > date } ?? rows.count
        let offset = min(first, max(0, rows.count - limit))
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("周" + days[day-1]).foregroundStyle(tint)
                Text(CampusDate.short(date)).monospacedDigit()
                Spacer(minLength: 2)
                Text("\(rows.count) 门").foregroundStyle(.secondary)
            }.font(.caption.bold())
            if rows.isEmpty { empty("今日无课") }
            ForEach(Array(rows.dropFirst(offset).prefix(limit)), id: \.self) { item in
                let span = plan.range(item, on: date)
                let live = span?.contains(date) == true
                HStack(spacing: 6) {
                    Capsule().fill(color(item.name)).frame(width: 3)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.name).font(.system(size: small ? 12 : 14, weight: .semibold))
                        if small {
                            Text(time(plan, item) + "  " + item.room).font(.system(size: 10)).foregroundStyle(.secondary)
                        }
                    }
                    if !small {
                        Spacer(minLength: 2)
                        Text(item.room).font(.caption2).foregroundStyle(.secondary)
                        Text(live ? "上课中" : time(plan, item)).font(.caption.bold()).monospacedDigit()
                    }
                }.lineLimit(1).minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity, maxHeight: small ? 32 : 38, alignment: .leading)
                    .background(tint.opacity(live ? 0.11 : 0), in: RoundedRectangle(cornerRadius: 5))
                    .opacity((span?.upperBound ?? .distantFuture) <= date ? 0.58 : 1)
            }
            Spacer(minLength: 0)
        }
    }

    func time(_ plan: Schedule, _ row: Schedule.Block) -> String {
        plan.bells[row.first].map { Schedule.Bell.clock($0.start) } ?? row.units
    }

    @ViewBuilder func focus(_ plan: Schedule, _ rows: [Schedule.Block]) -> some View {
        if let row = rows.first(where: { (plan.range($0, on: date)?.upperBound ?? .distantFuture) > date }) {
            let span = plan.range(row, on: date)
            let live = span?.contains(date) == true
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Label(span == nil ? "今日课程" : live ? "上课中" : "下一节", systemImage: "clock.fill")
                    Spacer(minLength: 1)
                    Text(row.units)
                }.font(.caption.bold()).foregroundStyle(tint)
                Spacer(minLength: 0)
                Text(row.name).font(.system(size: small ? 19 : 23, weight: .bold)).lineLimit(2).minimumScaleFactor(0.7)
                if !row.room.isEmpty { Text(row.room).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                if let span {
                    ProgressView(timerInterval: span.lowerBound...span.upperBound, countsDown: false).labelsHidden()
                        .tint(tint)
                    Text(time(plan, row) + " – " + (plan.bells[row.last].map { Schedule.Bell.clock($0.end) } ?? ""))
                        .font(.caption.monospacedDigit().bold())
                }
            }
        } else { empty(rows.isEmpty ? "今日无课" : "今日课程已结束") }
    }

    func grid(_ plan: Schedule, _ allRows: [Schedule.Block]) -> some View {
        let count = entry.showWeekend ? 7 : 5
        let rows = allRows.filter { (1...count).contains($0.day) }
        let axis: CGFloat = 39
        let minute = Int(date.timeIntervalSince(CampusDate.calendar.startOfDay(for: date))) / 60
        let active = plan.bells.first { $0.value.start <= minute && minute < $0.value.end }
        let units = max(8, rows.map(\.last).max() ?? 0)
        let monday = CampusDate.monday(containing: date)
        return GeometryReader { proxy in
            let width = (proxy.size.width - axis) / CGFloat(count)
            let height = (proxy.size.height - 34) / CGFloat(units)
            ZStack(alignment: .topLeading) {
                Text("第\(plan.week(date))周").font(.system(size: 10, weight: .bold))
                    .lineLimit(1).minimumScaleFactor(0.75).padding(.leading, 3).frame(width: axis, height: 30)
                if day <= count {
                    RoundedRectangle(cornerRadius: 7).fill(tint.opacity(0.07))
                        .frame(width: width-2, height: height * CGFloat(units))
                        .offset(x: axis + CGFloat(day-1)*width, y: 34)
                }
                ForEach(1...count, id: \.self) { n in
                    let stamp = CampusDate.addingDays(n-1, to: monday)
                    VStack(spacing: 1) {
                        Text(days[n-1])
                        Text("\(CampusDate.calendar.component(.day, from: stamp))")
                    }.font(.system(size: 11, weight: .bold))
                        .foregroundStyle(n == day ? Color.white : n >= 6 ? .orange : .secondary)
                        .frame(width: width-3, height: 30)
                        .background(n == day ? tint : .clear, in: RoundedRectangle(cornerRadius: 9))
                        .offset(x: axis + CGFloat(n-1)*width)
                }
                ForEach(1...units, id: \.self) { unit in
                    HStack(spacing: 0) {
                        VStack(spacing: 0) {
                            Text("\(unit)").font(.system(size: 12, weight: .bold))
                            if let bell = plan.bells[unit], height >= 25 {
                                Text(Schedule.Bell.clock(bell.start)).font(.system(size: 8)).foregroundStyle(.secondary)
                            }
                        }.frame(width: axis)
                            .foregroundStyle(active?.key == unit ? tint : Color.primary)
                        Rectangle().fill(.secondary.opacity(0.12)).frame(height: 0.5)
                    }.frame(height: height).offset(y: 34 + CGFloat(unit-1)*height)
                }
                ForEach(rows, id: \.self) { row in
                    let h = CGFloat(row.last-row.first+1)*height - 2
                    let location = row.room.replacingOccurrences(of: "临潼校区", with: "")
                        .replacingOccurrences(of: "（临潼）", with: "").trimmingCharacters(in: .whitespaces)
                    VStack(spacing: 2) {
                        Text(row.name).font(.system(size: width >= 46 ? 11 : 10, weight: .bold))
                            .lineLimit(h > 46 ? 4 : 2).layoutPriority(1)
                        if h > 46 && !location.isEmpty {
                            Text(location).font(.system(size: 9, weight: .medium)).lineLimit(2).opacity(0.91)
                        }
                    }
                        .multilineTextAlignment(.center).minimumScaleFactor(0.78)
                        .foregroundStyle(.white).padding(2)
                        .frame(width: width-2, height: h).clipped()
                        .background(color(row.name), in: RoundedRectangle(cornerRadius: 6))
                        .offset(x: axis + CGFloat(row.day-1)*width, y: 34 + CGFloat(row.first-1)*height)
                }
                if let active, (1...units).contains(active.key) {
                    let bell = active.value
                    let progress = CGFloat(minute - bell.start) / CGFloat(max(1, bell.end - bell.start))
                    Capsule().fill(Color.red).frame(width: 6, height: 1.5)
                        .overlay(alignment: .leading) { Circle().fill(.red).frame(width: 5, height: 5) }
                        .offset(x: axis - 6, y: 34 + (CGFloat(active.key-1) + progress)*height)
                }
                if rows.isEmpty { empty(count == 5 ? "周一至周五无课" : "本周无课").padding(.top, 34) }
            }
        }.padding(.horizontal, 6).padding(.vertical, 8)
    }
}

private struct CourseWidget {
    let style: Style
    let title: String
    let detail: String
    let sizes: [WidgetFamily]
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "FastXPU." + style.rawValue, provider: Provider()) {
            ScheduleCard(entry: $0, style: style)
        }.configurationDisplayName(title).description(detail).supportedFamilies(sizes)
    }
}

private struct TodayWidget: Widget {
    var body: some WidgetConfiguration {
        CourseWidget(style: .today, title: "今日课程", detail: "按时间查看课程和教室，优先显示接下来的课。", sizes: [.systemSmall,.systemMedium,.systemLarge]).body
    }
}

private struct FocusWidget: Widget {
    var body: some WidgetConfiguration {
        CourseWidget(style: .focus, title: "下一节课", detail: "查看正在上或即将开始的课。", sizes: [.systemSmall,.systemMedium]).body
    }
}

private struct WeekWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "FastXPU.week", intent: WeekSettings.self, provider: WeekProvider()) {
            ScheduleCard(entry: $0, style: .week)
        }.configurationDisplayName("本周课表").description("长按编辑小组件，可选择是否显示周六和周日。")
            .supportedFamilies([.systemLarge]).contentMarginsDisabled()
    }
}

@main
struct ScheduleWidgets: WidgetBundle {
    var body: some Widget {
        TodayWidget()
        FocusWidget()
        WeekWidget()
        PayWidget()
        TomorrowWidget()
        CountdownWidget()
        ExamsWidget()
        ShortcutsWidget()
        LockTodayWidget()
        LockNextWidget()
    }
}
