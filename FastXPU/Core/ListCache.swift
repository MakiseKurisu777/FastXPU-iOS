import Foundation

/// 主页卡片（未考考试 / 待办签到）的本地缓存：先秒开，再后台对账。
enum ListCache {
    private static func url(_ name: String) -> URL? {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
            .appendingPathComponent("cache-\(name).json")
    }

    static func load<T: Codable>(_ name: String, _ type: T.Type) -> T? {
        guard let u = url(name), let d = try? Data(contentsOf: u) else { return nil }
        return try? JSONDecoder().decode(T.self, from: d)
    }

    static func save<T: Codable>(_ name: String, _ v: T) {
        guard let u = url(name), let d = try? JSONEncoder().encode(v) else { return }
        try? d.write(to: u, options: .atomic)
    }
}

struct LoadTimeout: Error, LocalizedError {
    let seconds: Double
    var errorDescription: String? { "请求超时（\(Int(seconds)) 秒），点重试再试一次" }
}

/// 只恢复一次：给「请求 vs 超时」赛跑用
final class ResumeOnce<T>: @unchecked Sendable {
    private var cont: CheckedContinuation<T, Error>?
    private let lock = NSLock()

    func attach(_ c: CheckedContinuation<T, Error>) {
        lock.lock(); cont = c; lock.unlock()
    }

    func resume(_ r: Result<T, Error>) {
        lock.lock()
        guard let c = cont else { lock.unlock(); return }
        cont = nil
        lock.unlock()
        c.resume(with: r)
    }
}

/// 给异步操作加超时：到点抛错，不等底层请求自己结束。
/// 服务端不响应时不会永远转圈。
@MainActor
func withTimeout<T>(_ seconds: Double, _ op: @escaping () async throws -> T) async throws -> T {
    let box = ResumeOnce<T>()
    return try await withCheckedThrowingContinuation { cont in
        box.attach(cont)
        Task {
            do { box.resume(.success(try await op())) }
            catch { box.resume(.failure(error)) }
        }
        Task {
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            box.resume(.failure(LoadTimeout(seconds: seconds)))
        }
    }
}
