import Foundation

struct NetAccount {
    var userId: Int64
    var userName: String
    var realName: String
    var phone: String
    var groupName: String
    var serviceName: String
    var installLocal: String
    var useFlowMb: Double
    var useTimeMin: Int64
    var downFlowMb: Double
    var upFlowMb: Double
    var leftMoney: Double
    var leftFlow: Double
    var leftTime: Int64
    var ipMaxCount: Int
    var macList: [String]
}

struct OnlineLog {
    var loginTime: Int64
    var logoutTime: Int64
    var ip: String
    var mac: String
    var minutes: Int64
    var flowMb: Double
    var downMb: Double
    var upMb: Double
    var address: String
}

struct MonthBill {
    var startMs: Int64
    var endMs: Int64
    var groupName: String
    var useTimeMin: Double
    var useFlowMb: Double
    var settleMs: Int64
}

struct NetDevice: Equatable {
    var mac: String
    var kind: String
    var bindTime: String
    var ip: String
}

/// 校园网 Dr.COM 自助系统。
/// 页面服务端渲染，账号数据在内联 window.user 里；ajax 必须带 ajaxCsrfToken。
///
/// 安全提示：dashboard 页面把上网密码明文写在 window.user.userPassword，
/// 本类刻意不读取该字段，App 端也不展示。
@MainActor
final class DrApi {

    private let portalAt: String
    private let http = Http()
    private var csrf: String = ""

    init(portalAt: String) { self.portalAt = portalAt }

    private func ensureSession() async throws {
        if http.cookies.find("JSESSIONID") != nil, !csrf.isEmpty { return }
        _ = try await Portal.sso(portalAt, entry: "\(Const.dr)/Self/unlogin/oalogin", target: http)
        csrf = ""
        _ = try await loadDashboard()
    }

    /// 预加载：SSO + dashboard（顺带把 csrftoken 拿到）
    func warm() async throws {
        try await ensureSession()
    }

    /// 自助系统入口：走一遍全新 SSO，返回（落地 URL，cookie），交给 WebView 做解绑等操作。
    /// 解绑接口（服务 → 我的设备 → 解除绑定）官方没有开放出来，这里带用户去官方页面点。
    func selfEntry() async throws -> (String, [(String, String)]) {
        let fresh = Http()
        let finalUrl = try await Portal.sso(portalAt, entry: "\(Const.dr)/Self/unlogin/oalogin", target: fresh)
        return (finalUrl, fresh.cookies.all().map { ($0.name, $0.value) })
    }

    @discardableResult
    private func loadDashboard() async throws -> String {
        let r = try await http.get(
            "\(Const.dr)/Self/dashboard",
            headers: ["Referer": "\(Const.dr)/Self/", "X-Requested-With": "XMLHttpRequest"]
        )
        csrf = Portal.match(r.body, "csrftoken:\\s*'([^']+)'") ?? ""
        return r.body
    }

    private func ajax(_ path: String, params: [String: String] = [:]) async throws -> String {
        try await ensureSession()

        func call() async throws -> Resp {
            var all = params
            all["ajaxCsrfToken"] = csrf
            all["t"] = String(Int64(Date().timeIntervalSince1970 * 1000))
            let q = all.map { "\(Portal.urlEnc($0.key))=\(Portal.urlEnc($0.value))" }.joined(separator: "&")
            return try await http.get(
                "\(Const.dr)\(path)?\(q)",
                headers: ["Referer": "\(Const.dr)/Self/dashboard", "X-Requested-With": "XMLHttpRequest"]
            )
        }

        var r = try await call()
        if r.body.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("<") {
            // 拿到 HTML 说明会话被 webvpn 踢掉或过期，清 cookie 重走一次 SSO 再试
            LogStore.w("dr ajax 拿到 HTML（会话失效），重走 SSO")
            http.cookies.clear()
            csrf = ""
            _ = try await Portal.sso(portalAt, entry: "\(Const.dr)/Self/unlogin/oalogin", target: http)
            _ = try await loadDashboard()
            r = try await call()
        }
        if r.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "{}" }
        return r.body
    }

    private func user() async throws -> JO {
        try await ensureSession()
        var html = try await loadDashboard()
        if html.range(of: "window.user") == nil {
            // 会话被 webvpn 踢掉或过期：清 cookie 重走一次 SSO 再取
            LogStore.w("dr dashboard 无 window.user（\(html.count) 字节），重走 SSO")
            http.cookies.clear()
            csrf = ""
            _ = try await Portal.sso(portalAt, entry: "\(Const.dr)/Self/unlogin/oalogin", target: http)
            html = try await loadDashboard()
        }
        // 页面结构：(function (user) { window.user = user || {}; })({ ...50 个字段... });
        // 正则贪婪会吃到最后一个 })，这里用括号配对精确截取。
        let chars = Array(html)
        guard let i = html.range(of: "window.user") else {
            throw XpuError("dashboard 里没有 window.user（页面 \(html.count) 字节，开头 \(String(html.prefix(120)))）")
        }
        let iIdx = html.distance(from: html.startIndex, to: i.lowerBound)
        guard let jRange = html.range(of: "})(", range: i.lowerBound..<html.endIndex) else {
            throw XpuError("window.user 后面没有 })(（页面 \(html.count) 字节）")
        }
        let jIdx = html.distance(from: html.startIndex, to: jRange.lowerBound)
        guard let k = chars[jIdx...].firstIndex(of: "{") else {
            throw XpuError("})( 后面没有 {")
        }
        guard let raw = DrApi.balancedJson(chars, k) else {
            throw XpuError("window.user 的 JSON 括号不配对（页面 \(html.count) 字节）")
        }
        return JO.parse(raw) ?? JO(nil)
    }

    /// 从 s[start]=='{' 起按括号配对截出一段完整 JSON，字符串内的括号与转义不算
    static func balancedJson(_ s: [Character], _ start: Int) -> String? {
        var depth = 0
        var inStr = false
        var esc = false
        var p = start
        while p < s.count {
            let c = s[p]
            if inStr {
                if esc { esc = false }
                else if c == "\\" { esc = true }
                else if c == "\"" { inStr = false }
                p += 1
                continue
            }
            if c == "\"" { inStr = true }
            else if c == "{" { depth += 1 }
            else if c == "}" {
                depth -= 1
                if depth == 0 { return String(s[start...p]) }
            }
            p += 1
        }
        return nil
    }

    func account() async throws -> NetAccount {
        let u = try await user()
        let g = u.obj("userGroup")
        let sd = u.obj("serviceDefault")
        var groupName = g.str("userGroupName")
        groupName = groupName.components(separatedBy: "|").first ?? groupName
        let ext = u.objOrNil("userExtar")
        let uid: Int64 = ext != nil ? Int64(ext!.dbl("userId")) : Int64(u.dbl("userId"))
        return NetAccount(
            userId: uid,
            userName: u.str("userName"),
            realName: u.str("userRealName"),
            phone: u.str("userPhone"),
            groupName: groupName,
            serviceName: sd.str("defaultName").trimmingCharacters(in: .whitespaces),
            installLocal: u.str("installLocal"),
            useFlowMb: u.dbl("useFlow"),
            useTimeMin: Int64(u.dbl("useTime")),
            downFlowMb: u.dbl("internetDownFlow"),
            upFlowMb: u.dbl("internetUpFlow"),
            leftMoney: u.dbl("leftMoney"),
            leftFlow: u.dbl("leftFlow"),
            leftTime: Int64(u.dbl("leftTime")),
            ipMaxCount: g.dict?["ipMaxCount"] == nil ? 1 : g.int("ipMaxCount"),
            macList: u.str("macAddress").components(separatedBy: ";").filter { !$0.isEmpty }
        )
    }

    func onlineLogs(start: String, end: String, page: Int = 1, size: Int = 20) async throws -> ([OnlineLog], Int) {
        let body = try await ajax("/Self/bill/getUserOnlineLog", params: [
            "pageNumber": "\(page)", "pageSize": "\(size)",
            "startTime": start, "endTime": end,
            "sortName": "loginTime", "sortOrder": "DESC",
        ])
        let j = JO.parse(body) ?? JO(nil)
        let rows = j.arr("rows")
        let list = rows.map { o in
            OnlineLog(
                loginTime: Int64(o.dbl("loginTime")),
                logoutTime: Int64(o.dbl("logoutTime")),
                ip: o.str("userIp"),
                mac: o.str("macAddress"),
                minutes: Int64(o.dbl("time")),
                flowMb: o.dbl("flow"),
                downMb: o.dbl("internetDownFlow"),
                upMb: o.dbl("internetUpFlow"),
                address: o.str("userAddress")
            )
        }
        return (list, j.dict?["total"] == nil ? list.count : j.int("total"))
    }

    /// 月账单。rows 是位置数组：[开始ms, 结束ms, 套餐, 基础费, 0.0, 时长分, 流量MB, 结算ms]
    func monthBills(year: Int, page: Int = 1, size: Int = 12) async throws -> ([MonthBill], JO) {
        let body = try await ajax("/Self/bill/getMonthPay", params: [
            "year": "\(year)", "pageNumber": "\(page)", "pageSize": "\(size)",
        ])
        let j = JO.parse(body) ?? JO(nil)
        let list = j.arr("rows").map { a -> MonthBill in
            var groupName = a[2].asString
            groupName = groupName.components(separatedBy: "|").first ?? groupName
            return MonthBill(
                startMs: Int64(a[0].asDouble),
                endMs: Int64(a[1].asDouble),
                groupName: groupName,
                useTimeMin: a[5].asDouble,
                useFlowMb: a[6].asDouble,
                settleMs: Int64(a[7].asDouble)
            )
        }
        return (list, j.obj("summary"))
    }

    func devices() async throws -> [NetDevice] {
        let body = try await ajax("/Self/service/getMacList")
        let j = JO.parse(body) ?? JO(nil)
        return j.arr("rows").map { a in
            var kind = a[2].asString
            if kind.hasPrefix("#") { kind = String(kind.dropFirst()) }
            return NetDevice(mac: a[1].asString, kind: kind,
                             bindTime: a[3].asString, ip: a[4].asString)
        }
    }
}
