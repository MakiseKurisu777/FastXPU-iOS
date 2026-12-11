import Foundation

/// 付款码和历史报表共用一份完整流水缓存。
enum TradeCache {
    private static var dir: URL {
        let url = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FastXPU", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static var file: URL { dir.appendingPathComponent("trades-all.json") }

    static func save(_ ledger: TradeHistory) {
        guard ledger.isComplete, let data = try? JSONEncoder().encode(ledger) else { return }
        try? data.write(to: file, options: .atomic)
    }

    static func load() -> TradeHistory? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        if let ledger = try? JSONDecoder().decode(TradeHistory.self, from: data) { return ledger }
        // 旧版只缓存数组，无法判断哪些月份成功。
        return (try? JSONDecoder().decode([Trade].self, from: data)).map {
            TradeHistory(rows: $0, isComplete: false)
        }
    }

    static func clear() {
        for name in ["trades-all.json", "trades-30.json", "trades-90.json", "trades-180.json"] {
            try? FileManager.default.removeItem(at: dir.appendingPathComponent(name))
        }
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

    static func clear() {
        try? FileManager.default.removeItem(at: file)
    }

    static func load() -> (months: [BathMonth], savedAt: Date)? {
        guard let d = try? Data(contentsOf: file),
              let m = try? JSONDecoder().decode([BathMonth].self, from: d),
              !m.isEmpty else { return nil }
        let at = (try? FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date) ?? Date()
        return (m, at)
    }
}
