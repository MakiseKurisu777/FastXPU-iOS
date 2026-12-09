import Foundation

/// 流水磁盘缓存：和课表一样，进页面先渲染本地数据，后台静默补最新。
/// 按「天数档位」各存一份，避免 30/90/180 互相覆盖。
enum TradeCache {

    private static var dir: URL {
        let u = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FastXPU", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    private static func file(_ days: Int) -> URL {
        dir.appendingPathComponent(days <= 0 ? "trades-all.json" : "trades-\(days).json")
    }

    static func save(_ list: [Trade], days: Int) {
        guard let d = try? JSONEncoder().encode(list) else { return }
        try? d.write(to: file(days), options: .atomic)
    }

    static func load(days: Int) -> (list: [Trade], savedAt: Date)? {
        let f = file(days)
        guard let d = try? Data(contentsOf: f),
              let list = try? JSONDecoder().decode([Trade].self, from: d),
              !list.isEmpty else { return nil }
        let at = (try? FileManager.default.attributesOfItem(atPath: f.path)[.modificationDate] as? Date) ?? Date()
        return (list, at)
    }

    static func clear() {
        for d in [0, 30, 90, 180] { try? FileManager.default.removeItem(at: file(d)) }
    }
}

/// 洗澡记录缓存：和流水一样，进页面先渲染本地，后台静默补最新
enum BathCache {
    private static var file: URL {
        let u = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FastXPU", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u.appendingPathComponent("bath-records.json")
    }

    static func save(_ months: [BathMonth]) {
        guard let d = try? JSONEncoder().encode(months) else { return }
        try? d.write(to: file, options: .atomic)
    }

    static func load() -> (months: [BathMonth], savedAt: Date)? {
        guard let d = try? Data(contentsOf: file),
              let m = try? JSONDecoder().decode([BathMonth].self, from: d),
              !m.isEmpty else { return nil }
        let at = (try? FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date) ?? Date()
        return (m, at)
    }
}
