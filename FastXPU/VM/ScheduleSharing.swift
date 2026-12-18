import Foundation
import WidgetKit

@MainActor
enum ScheduleSharing {
    private static var enrichment: Task<Void, Never>?
    static func publishExams(_ exams: [Exam]) {
        guard let file = ExamWindow.file else { return }
        let now = Date()
        let items = exams.compactMap { exam -> ExamWindow? in
            let window = exam.window
            return ExamWindow.pending(state: exam.state, window: window, at: now) ? window : nil
        }.sorted { ($0.start ?? $0.day) < ($1.start ?? $1.day) }
        guard ExamWindow.read() != items else { return }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(items).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            WidgetCenter.shared.reloadTimelines(ofKind: "FastXPU.exams")
        } catch { LogStore.w("考试小组件同步失败") }
    }

    static func clear() {
        enrichment?.cancel()
        for file in [Schedule.file, ExamWindow.file].compactMap({ $0 }) where FileManager.default.fileExists(atPath: file.path) {
            do { try FileManager.default.removeItem(at: file) }
            catch { LogStore.w("小组件课表清除失败") }
        }
        WidgetCenter.shared.reloadAllTimelines()
    }

    static func publish(_ table: Timetable, reference: PortalWeek, api: JwApi) {
        guard Schedule.file != nil, let monday = CampusDate.parseDay(reference.startDate) else { return }
        let rows = table.lessons.flatMap { lesson in
            lesson.slots.compactMap { slot -> Schedule.Block? in
                guard (1...7).contains(slot.weekday), slot.startUnit > 0,
                      slot.endUnit >= slot.startUnit, slot.endUnit <= 24 else { return nil }
                return Schedule.Block(name: lesson.courseName, room: slot.place, day: slot.weekday,
                                      first: slot.startUnit, last: slot.endUnit, weeks: slot.weeks)
            }
        }
        var times = [Int: Schedule.Bell]()
        for (index, raw) in reference.unitTimes.enumerated() {
            let parts = raw.split(separator: ":")
            guard parts.count >= 2, let h = Int(parts[0]), let m = Int(parts[1]),
                  (0..<24).contains(h), (0..<60).contains(m) else { continue }
            let start = h * 60 + m
            times[index + 1] = .init(start: start, end: start + 50)
        }
        let first = CampusDate.addingDays((1 - reference.week) * 7, to: monday)
        let previous = Schedule.read()
        if previous?.firstMonday == first, let bells = previous?.bells, !bells.isEmpty { times = bells }
        var schedule = Schedule(firstMonday: first,
                                lastWeek: max(20, table.weekIndices.max() ?? 0, rows.flatMap(\.weeks).max() ?? 0),
                                blocks: rows, bells: times)
        save(schedule)
        enrichment?.cancel()
        enrichment = Task {
            guard let units = try? await api.courseUnits(), !Task.isCancelled else { return }
            for unit in units where unit.indexNo > 0 {
                if let a = Schedule.Bell.minute(unit.startTime), let b = Schedule.Bell.minute(unit.endTime), a < b {
                    schedule.bells[unit.indexNo] = .init(start: a, end: b)
                }
            }
            save(schedule)
        }
    }

    private static func save(_ value: Schedule) {
        guard let file = Schedule.file else { return }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(value)
            try data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            WidgetCenter.shared.reloadAllTimelines()
        } catch { LogStore.w("小组件课表同步失败") }
    }
}
