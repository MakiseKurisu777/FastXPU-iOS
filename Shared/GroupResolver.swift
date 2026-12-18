import Foundation

enum GroupResolver {
    // Profiles only suggest candidates. iOS must still grant access to the container.
    static func groups(in profile: Data) -> Set<String>? {
        guard let begin = profile.range(of: Data("<plist".utf8)),
              let end = profile.range(of: Data("</plist>".utf8), in: begin.lowerBound..<profile.endIndex),
              let root = try? PropertyListSerialization.propertyList(
                from: profile[begin.lowerBound..<end.upperBound], format: nil) as? [String: Any],
              let grants = root["Entitlements"] as? [String: Any] else { return nil }
        let groups = grants["com.apple.security.application-groups"] as? [String] ?? []
        return Set(groups.filter { $0.hasPrefix("group.") && !$0.contains("*") && !$0.contains("/") })
    }

    static func candidates(preferred: String, host: Data?, widget: Data?) -> [String] {
        let a = host.flatMap(groups(in:))
        let b = widget.flatMap(groups(in:))
        let common: Set<String>
        switch (a,b) {
        case let (.some(left), .some(right)): common = left.intersection(right)
        case let (.some(only), nil), let (nil, .some(only)): common = only
        default: return [preferred]
        }
        if common.isEmpty { return [preferred] }
        return (common.contains(preferred) ? [preferred] : []) + common.subtracting([preferred]).sorted()
    }

    #if os(iOS)
    static let selected: (name: String, root: URL)? = {
        let bundle = Bundle.main
        let own = bundle.bundleURL
        let ext = own.pathExtension == "appex"
        let host = ext ? own.deletingLastPathComponent().deletingLastPathComponent() : own
        let widget = ext ? own : host.appendingPathComponent("PlugIns/ScheduleWidgets.appex")
        func profile(_ url: URL) -> Data? {
            try? Data(contentsOf: url.appendingPathComponent("embedded.mobileprovision"))
        }
        let preferred = bundle.object(forInfoDictionaryKey: "ScheduleGroup") as? String ?? "group.local.fastxpu.ios"
        for name in candidates(preferred: preferred, host: profile(host), widget: profile(widget)) {
            if let root = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: name) {
                return (name, root)
            }
        }
        return nil
    }()

    static var diagnostic: String {
        guard let selected else { return "未取得共享容器。请保留课表扩展，并为主程序和扩展签入相同的 App Group。" }
        let state = Schedule.read() == nil ? "未读取到快照，请刷新课表。" : "主程序已读回课表快照。"
        return "共享组尾号 · \(selected.name.suffix(6))\n\(state)\n同一共享组内的其他应用也可能读取课表。"
    }
    #endif
}
