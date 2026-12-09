import Foundation

/// 学校 webvpn 网关映射 —— **跟随服务端**。
///
/// 实测（2026-12-08）：
///  - 校内网直连 jwglxt / dr，服务端 302 直接跳门户，流程干净；
///  - 校外网直连 jwglxt / dr，服务端 302 跳 `webvpn.xpu.edu.cn/https/<hex>/…`。
///
/// 所以不能主动改写，也不能完全不管：SSO 逐跳时把服务端给的 webvpn 前缀学下来，
/// 之后该 host 的所有请求自动改写成代理地址，cookie 域才对得上。
/// 没学到映射的主机（yktyd / wzxy / xpuxg / sz）保持直连。
enum WebVpn {

    private static let gw = "webvpn.xpu.edu.cn"
    static let enabled = true

    private static var map: [String: String] = [:]

    private static func re() -> NSRegularExpression? {
        try? NSRegularExpression(pattern: "^(https?)://\(gw)/(https?)/([0-9a-f]+)/")
    }

    static func learn(fromUrl: String, location: String) {
        guard enabled, let regex = re() else { return }
        let range = NSRange(location.startIndex..<location.endIndex, in: location)
        guard let m = regex.firstMatch(in: location, range: range),
              let u = URL(string: fromUrl), let host = u.host, host != gw else { return }

        let matched = (location as NSString).substring(with: m.range)
        let proxiedPath = String(location.dropFirst(matched.count)).components(separatedBy: "?").first ?? ""
        let fromPath = u.path.isEmpty ? "/" : u.path
        if proxiedPath.lowercased() != String(fromPath.dropFirst()).lowercased(),
           ("/" + proxiedPath).lowercased() != fromPath.lowercased() {
            LogStore.d("webvpn 跳过非同一路径: \(host) \(fromPath) <- \(proxiedPath)")
            return
        }

        let scheme = (location as NSString).substring(with: m.range(at: 1))
        let inner = (location as NSString).substring(with: m.range(at: 2))
        let hex = (location as NSString).substring(with: m.range(at: 3))
        let prefix = "\(scheme)://\(gw)/\(inner)/\(hex)"
        if map[host] != prefix {
            map[host] = prefix
            LogStore.i("webvpn 映射: \(host) -> \(prefix)")
        }
    }

    static func rewrite(_ url: String) -> String {
        guard enabled, let u = URL(string: url), let host = u.host, host != gw else { return url }
        guard let p = map[host] else { return url }
        let path = u.path.isEmpty ? "/" : u.path
        let q = u.query.map { "?\($0)" } ?? ""
        return p + path + q
    }

    static func known(_ host: String) -> String? { map[host] }
    static func clear() { map.removeAll() }
}
