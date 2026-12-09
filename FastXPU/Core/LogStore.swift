import Foundation
import UIKit

/// 应用内日志：App 启动就开始记，每条实时落盘。
///
/// 真机「一点日志页就闪退」的根因是内存：官方 H5 回传的整包 JSON、异常堆栈这类超长行
/// 被整条留在内存数组里（最多 3000 条），进日志页时一次性 diff 渲染直接顶爆内存。
/// 现在的做法：
///  - 每条同步写进常开 FileHandle，进程被杀也不丢（页缓存由内核落盘）
///  - 单条截断到 2000 字，超长内容只留头部 + 「共 N 字」标记
///  - 内存只留最近 400 条给界面实时看，全量内容在文件里
///  - 日志页按尾部增量读（每次 256 KB），绝不整文件读进内存
///  - 历史文件只留最近 12 个，单文件 1 MB
enum LogStore {

    private static let maxMem = 400
    private static let maxLine = 2000
    private static let maxFile: Int64 = 1024 * 1024
    private static let maxFiles = 12
    private static let endMark = "xpu-last-end.txt"

    private static var mem: [String] = []
    private static let lock = NSLock()
    private static var handle: FileHandle?
    private static var written: Int64 = 0
    private static var dir: URL?
    private static var file: URL?
    private static var sessionStart = ""
    private static var lost = 0

    // MARK: - 初始化

    static func initStore() {
        let d = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        dir = d

        let now = Date()
        sessionStart = full(now)
        let f = d.appendingPathComponent("xpu-\(stamp(now)).log")
        file = f
        let lastEnd = (try? String(contentsOf: d.appendingPathComponent(endMark), encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let ver = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        var head = "# session start=\(sessionStart) | app=\(ver)(\(build))"
        head += " | iOS \(UIDevice.current.systemVersion) | \(UIDevice.current.model)"
        if let le = lastEnd, !le.isEmpty { head += " | 上次会话结束=\(le)" }
        open(f)
        append(head)

        pruneOld()
        installCrashHandler()
        installLifecycle()
    }

    private static func open(_ f: URL) {
        if !FileManager.default.fileExists(atPath: f.path) {
            try? Data().write(to: f)
        }
        handle = try? FileHandle(forWritingTo: f)
        written = Int64(fileSize(f))
    }

    /// 历史文件只留最近 maxFiles 个
    private static func pruneOld() {
        let all = files()
        guard all.count > maxFiles else { return }
        for f in all.dropFirst(maxFiles) where f != file {
            try? FileManager.default.removeItem(at: f)
        }
    }

    /// 切后台 / 退出 / 失活时刷盘并补尾行，进程被杀也不丢最后一段
    private static func installLifecycle() {
        let nc = NotificationCenter.default
        nc.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
            LogStore.endSession("退到后台")
        }
        nc.addObserver(forName: UIApplication.willTerminateNotification, object: nil, queue: .main) { _ in
            LogStore.endSession("退出")
        }
        nc.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { _ in
            LogStore.flushSync()
        }
    }

    // MARK: - 写入口

    static func d(_ msg: String) { write("D", msg, nil) }
    static func i(_ msg: String) { write("I", msg, nil) }
    static func w(_ msg: String) { write("W", msg, nil) }
    static func e(_ msg: String, _ t: Error? = nil) { write("E", msg, t) }

    /// 记一次请求：方法、URL、状态码、耗时、重定向目标
    static func http(_ method: String, _ url: String, _ code: Int, _ ms: Int, _ location: String? = nil) {
        var s = "\(method) \(url) -> \(code) \(ms)ms"
        if let l = location { s += " loc=\(l)" }
        write("D", s, nil)
    }

    static func httpFail(_ method: String, _ url: String, _ ms: Int, _ t: Error) {
        write("E", "\(method) \(url) FAILED \(ms)ms", t)
    }

    /// 官方 H5 回传的内容（console / uni.request / 弹窗 / storage）
    static func js(_ tag: String, _ json: String) { write("I", "JS[\(tag)] \(json)", nil) }

    /// WebView 生命周期
    static func web(_ msg: String) { write("I", "WEB \(msg)", nil) }

    /// 界面事件
    static func ui(_ msg: String) { write("I", "UI \(msg)", nil) }

    private static func write(_ level: String, _ msg: String, _ t: Error?) {
        var line = ""
        lock.lock()
        if lost > 0 { line += "!! 之前有 \(lost) 条日志写盘失败 !!\n"; lost = 0 }
        lock.unlock()

        var body = msg
        if body.count > maxLine {
            body = String(body.prefix(maxLine)) + "…（截断，共 \(msg.count) 字）"
        }
        line += "\(ts(Date())) \(level) \(body)"
        if let t {
            line += "\n" + String(String(describing: t).prefix(600))
            line += "\n" + (t as NSError).localizedDescription
        }

        lock.lock()
        mem.append(line)
        if mem.count > maxMem { mem.removeFirst(mem.count - maxMem) }
        lock.unlock()

        append(line)
    }

    /// 同步写进当前文件；超上限就轮转
    private static func append(_ line: String) {
        lock.lock()
        defer { lock.unlock() }
        guard let cur = file else { return }
        if written > maxFile { rotateLocked(cur) }
        guard let h = handle else { lost += 1; return }
        let data = Data((line + "\n").utf8)
        do {
            try h.write(contentsOf: data)
            written += Int64(data.count)
        } catch {
            lost += 1
        }
    }

    private static func rotateLocked(_ cur: URL) {
        try? handle?.closeFile()
        let nf = (dir ?? cur.deletingLastPathComponent())
            .appendingPathComponent("xpu-\(stamp(Date())).log")
        file = nf
        try? Data().write(to: nf)
        handle = try? FileHandle(forWritingTo: nf)
        written = 0
        let head = Data("# session continue from \(cur.lastPathComponent) at \(full(Date()))\n".utf8)
        if let h = handle {
            try? h.write(contentsOf: head)
            written += Int64(head.count)
        }
    }

    // MARK: - 读

    /// 内存里的最近日志，界面实时看用
    static func recent() -> [String] {
        lock.lock(); defer { lock.unlock() }
        return mem
    }

    /// 磁盘上的日志文件，新的在前
    static func files() -> [URL] {
        guard let d = dir,
              let list = try? FileManager.default.contentsOfDirectory(
                at: d, includingPropertiesForKeys: [.contentModificationDateKey]) else { return [] }
        return list
            .filter { $0.lastPathComponent.hasPrefix("xpu-") || $0.lastPathComponent.hasPrefix("crash-") }
            .sorted { a, b in
                let da = (try? a.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let db = (try? b.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return da > db
            }
    }

    static func dirPath() -> String { dir?.path ?? "" }
    static func currentFile() -> URL? { file }

    static func fileSize(_ f: URL) -> Int {
        Int((try? FileManager.default.attributesOfItem(atPath: f.path)[.size] as? Int64) ?? 0)
    }

    /// 读文件尾部 bytes 字节；从中间开始读时丢掉第一行残缺内容
    static func readTail(_ f: URL, bytes: Int) -> String {
        guard let h = try? FileHandle(forReadingFrom: f) else { return "" }
        defer { try? h.close() }
        let size = (try? h.seekToEnd()) ?? 0
        let from = size > UInt64(bytes) ? size - UInt64(bytes) : 0
        try? h.seek(toOffset: from)
        guard let data = try? h.readToEnd(), !data.isEmpty else { return "" }
        if from > 0, let i = data.firstIndex(of: 0x0A) {
            return String(decoding: data[(i + 1)...], as: UTF8.self)
        }
        return String(decoding: data, as: UTF8.self)
    }

    static func readHead(_ f: URL, bytes: Int) -> String {
        guard let h = try? FileHandle(forReadingFrom: f) else { return "" }
        defer { try? h.close() }
        try? h.seek(toOffset: 0)
        let data = (try? h.read(upToCount: bytes)) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    /// 某个文件的时段，形如 "09:30:12 ~ 10:35:49"；没写尾行就是「进行中」
    /// 只读头 512 字节 + 尾 4 KB，不整文件读
    static func sessionRange(_ f: URL) -> String {
        let head = readHead(f, bytes: 512)
        let start = firstMatch(head, "start=([\\d-]+ [\\d:]+)")?.suffix(8) ?? "?"
        let tailText = readTail(f, bytes: 4096)
        let end = firstMatch(tailText, "end=([\\d-]+ [\\d:]+)")?.suffix(8) ?? ""
        return "\(start) ~ \(end.isEmpty ? "进行中" : end)"
    }

    private static func firstMatch(_ s: String, _ pattern: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: s, range: NSRange(s.startIndex..<s.endIndex, in: s)),
              let r = Range(m.range(at: 1), in: s) else { return nil }
        return String(s[r])
    }

    /// 清空：删掉历史文件，当前会话文件只留一行头
    static func clear() {
        lock.lock(); mem.removeAll(); lock.unlock()
        let cur = file
        for f in files() where f != cur { try? FileManager.default.removeItem(at: f) }
        guard let cur else { return }
        lock.lock()
        try? handle?.closeFile()
        try? Data().write(to: cur)
        handle = try? FileHandle(forWritingTo: cur)
        written = 0
        lock.unlock()
        append("# session start=\(sessionStart) | 已清空 \(full(Date()))")
    }

    // MARK: - 会话

    /// 立刻把缓冲刷到磁盘
    static func flushSync() {
        lock.lock()
        handle?.synchronizeFile()
        lock.unlock()
    }

    /// 会话结束：追加尾行并记下结束时刻
    static func endSession(_ reason: String) {
        guard let f = file, let d = dir else { return }
        let end = full(Date())
        append("# session end=\(end) (\(reason))")
        try? end.write(to: d.appendingPathComponent(endMark), atomically: true, encoding: .utf8)
        flushSync()
    }

    private static func installCrashHandler() {
        NSSetUncaughtExceptionHandler { ex in
            LogStore.crashWrite("exception=\(ex.name.rawValue)\nreason=\(ex.reason ?? "")\n\n\(ex.callStackSymbols.joined(separator: "\n"))")
        }
        for sig in [SIGABRT, SIGSEGV, SIGBUS, SIGILL, SIGFPE] {
            signal(sig) { s in
                LogStore.crashWrite("signal=\(s)")
            }
        }
    }

    /// 崩溃路径不能碰锁（可能死锁），直接另开句柄同步落盘
    private static func crashWrite(_ text: String) {
        guard let d = dir else { return }
        let f = d.appendingPathComponent("crash-\(stamp(Date())).txt")
        let body = "time=\(ts(Date()))\n\(String(text.prefix(4000)))\n"
        try? body.write(to: f, atomically: true, encoding: .utf8)
        if let cur = file, let h = try? FileHandle(forWritingTo: cur) {
            try? h.seekToEnd()
            try? h.write(contentsOf: Data("# session end=\(full(Date())) (崩溃)\n".utf8))
            try? h.close()
        }
    }

    // MARK: - 时间格式

    private static func fmt(_ pattern: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = pattern
        return f
    }
    private static func ts(_ d: Date) -> String { fmt("MM-dd HH:mm:ss.SSS").string(from: d) }
    private static func full(_ d: Date) -> String { fmt("yyyy-MM-dd HH:mm:ss").string(from: d) }
    private static func stamp(_ d: Date) -> String { fmt("yyyyMMdd_HHmmss").string(from: d) }
}
