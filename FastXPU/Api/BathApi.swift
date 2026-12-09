import Foundation

struct BathUser {
    var nickName: String
    var userCode: String
    var deptName: String
    var postName: String
    var userId: Int
}

struct BathAcc {
    var accTypeCode: String
    var accTypeName: String
    var balance: Int
}

struct BathDetail: Equatable, Codable {
    var transactionId: String
    var deviceName: String
    var deviceCode: String
    var usedAmount: Int   // 分
    var usedTime: Int     // 秒
    var usedWater: Int
    var accTime: String
    var startTime: String
    var endTime: String
    var status: Int
}

struct BathMonth: Equatable, Codable {
    var month: String
    var totalAmount: Int
    var details: [BathDetail]
}

struct WaterCode {
    var bookCode: String
    var resetCount: Int
}

/// 浴室（cloud-water / 完美校园），与一卡通 SPA 是两套系统。
/// Header 需要 Captcha + Signdata（SM3）+ Bearer jwt，jwt 来自 SSO 落地的 cookie。
@MainActor
final class BathApi {

    private let portalAt: String
    private let http = Http()
    private var jwt: String = ""
    /// 单飞：浴室页同时发取码/记录/统计多个请求，不能每个都走一遍 SSO
    private var jwtTask: Task<String, Error>?

    init(portalAt: String) { self.portalAt = portalAt }

    private func ensureJwt(force: Bool = false) async throws -> String {
        if force {
            jwt = ""
            jwtTask = nil
            http.cookies.clear()
        }
        if !jwt.isEmpty { return jwt }
        if let t = jwtTask { return try await t.value }
        let task = Task { try await self.fetchJwt() }
        jwtTask = task
        do {
            let v = try await task.value
            jwt = v
            jwtTask = nil
            return v
        } catch {
            jwtTask = nil
            throw error
        }
    }

    private func fetchJwt() async throws -> String {
        let entry = "\(Const.ykt)/server/auth/host/open?host=31&org=2&mer=0&app=KOY6lu1vH4"
        _ = try await Portal.sso(portalAt, entry: entry, target: http)
        guard let v = http.cookies.find("jwt")?.value, !v.isEmpty else {
            throw XpuError("SSO 未拿到 jwt")
        }
        return v
    }

    private func headers() -> [String: String] {
        let captcha = Crypto.randomCaptcha()
        return [
            "Captcha": captcha,
            "Authorization": "Bearer \(jwt)",
            "Signdata": Crypto.bathSign(captcha),
            "Referer": "\(Const.ykt)/user/",
            "Origin": Const.ykt,
        ]
    }

    private func get(_ path: String, params: [String: String] = [:]) async throws -> JO {
        var body = try await getOnce(path, params: params, forceLogin: false)
        if BathApi.sessionExpired(body) {
            LogStore.w("浴室 \(path) 会话失效，重登后重试")
            body = try await getOnce(path, params: params, forceLogin: true)
        }
        return try BathApi.decode(body, path: path)
    }

    private func getOnce(_ path: String, params: [String: String], forceLogin: Bool) async throws -> String {
        _ = try await ensureJwt(force: forceLogin)
        var q = ""
        if !params.isEmpty {
            q = "?" + params.map { "\(Portal.urlEnc($0.key))=\(Portal.urlEnc($0.value))" }.joined(separator: "&")
        }
        return try await http.get(Const.ykt + path + q, headers: headers()).body
    }

    private func post(_ path: String, payload: [String: Any] = [:]) async throws -> JO {
        var body = try await postOnce(path, payload: payload, forceLogin: false)
        if BathApi.sessionExpired(body) {
            LogStore.w("浴室 \(path) 会话失效，重登后重试")
            body = try await postOnce(path, payload: payload, forceLogin: true)
        }
        return try BathApi.decode(body, path: path)
    }

    private func postOnce(_ path: String, payload: [String: Any], forceLogin: Bool) async throws -> String {
        _ = try await ensureJwt(force: forceLogin)
        return try await http.postJson(Const.ykt + path, json: JO.stringify(payload), headers: headers()).body
    }

    private static func decode(_ body: String, path: String) throws -> JO {
        let j = JO.parse(body) ?? JO(nil)
        if j.int("code") != 200 {
            let m = j.str("msg")
            throw XpuError(m.isEmpty ? "浴室请求失败: \(path)" : m)
        }
        return j.obj("data")
    }

    /// code 401/403，或 msg 里提到登录/token/过期，都按会话失效处理
    private static func sessionExpired(_ body: String) -> Bool {
        let j = JO.parse(body) ?? JO(nil)
        let code = j.int("code")
        if code == 401 || code == 403 { return true }
        let m = j.str("msg")
        return m.contains("登录") || m.contains("token") || m.contains("Token") || m.contains("过期")
    }

    /// cloud-water 的 jwt。官方充值页同一个包里带着浴室模块，它只认这个 token
    func token() async throws -> String {
        try await ensureJwt()
    }

    /// 预加载：只把 jwt 拿到手，不发业务请求
    func warm() async throws {
        _ = try await ensureJwt()
    }

    func user() async throws -> BathUser {
        let o = try await get("/api/v1/app/base-user/getUserData")
        return BathUser(nickName: o.str("nickName"), userCode: o.str("userCode"),
                        deptName: o.str("deptName"), postName: o.str("postName"),
                        userId: o.int("userId"))
    }

    func accounts() async throws -> [BathAcc] {
        _ = try await ensureJwt()
        let r = try await http.get(Const.ykt + "/api/v1/app/account-user-data/getAccountData", headers: headers())
        let j = JO.parse(r.body) ?? JO(nil)
        return j.arr("data").map { o in
            BathAcc(accTypeCode: o.str("accTypeCode"), accTypeName: o.str("accTypeName"),
                    balance: o.int("balance"))
        }
    }

    /// 洗澡消费明细（/account-debit-rec）：官方「用水记录」页的调用方式是
    /// `?pageIndex&pageSize&queryTime=YYYY-MM&accTypeCode=` —— queryTime 是月份，
    /// 不传只回当月，所以必须按月循环，月内再按 pageIndex 翻到 count 为止。
    func debitRecords(month: String, pageIndex: Int = 1, pageSize: Int = 30) async throws -> (months: [BathMonth], total: Int) {
        let path = "/api/v1/app/account-debit-rec"
        let params = ["pageIndex": "\(pageIndex)", "pageSize": "\(pageSize)", "queryTime": month, "accTypeCode": ""]
        var body = try await getOnce(path, params: params, forceLogin: false)
        if BathApi.sessionExpired(body) {
            LogStore.w("浴室 \(path) 会话失效，重登后重试")
            body = try await getOnce(path, params: params, forceLogin: true)
        }
        let o = try BathApi.decode(body, path: path)
        let months = o.arr("list").map { m in
            BathMonth(
                month: BathApi.monthKey(m.str("month")),
                totalAmount: m.int("totalAmount"),
                details: (m.has("detail") ? m.arr("detail") : m.arr("details")).map { d in
                    BathDetail(
                        transactionId: d.str("transactionId"),
                        deviceName: d.str("deviceName"),
                        deviceCode: d.str("deviceCode"),
                        usedAmount: d.int("usedAmount"),
                        usedTime: d.int("usedTime"),
                        usedWater: d.int("usedWater"),
                        accTime: d.str("accTime"),
                        startTime: d.str("startTime"),
                        endTime: d.str("endTime"),
                        status: d.int("status")
                    )
                }
            )
        }
        return (months, o.int("count"))
    }

    /// "2026-12" / "2026-12-01" / "2026/12" 统一成 "2026-12"
    static func monthKey(_ s: String) -> String {
        let t = s.replacingOccurrences(of: "/", with: "-")
        return t.count >= 7 ? String(t.prefix(7)) : t
    }

    /// 生成洗澡用水码（9 位）。
    func applyWaterCode() async throws -> WaterCode {
        let o = try await post("/api/v1/app/base-bath-room/applyWaterCode")
        return WaterCode(bookCode: o.str("bookCode"), resetCount: o.int("resetCount"))
    }

    /// 重置用水码，会消耗重置次数。
    func resetCode() async throws -> WaterCode {
        let o = try await post("/api/v1/app/base-bath-room/resetCode")
        return WaterCode(bookCode: o.str("bookCode"), resetCount: o.int("resetTimes"))
    }

    /// 洗澡记录：按自然月逐个查（官方用水记录页就是这么取的），默认回溯 12 个月。
    func allDebitRecords(monthsBack: Int = 12, maxPages: Int = 5) async throws -> [BathMonth] {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM"
        f.timeZone = TimeZone(identifier: "Asia/Shanghai")
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        let thisMonth = cal.date(from: cal.dateComponents([.year, .month], from: Date())) ?? Date()
        var out: [BathMonth] = []
        for i in 0..<monthsBack {
            guard let d = cal.date(byAdding: .month, value: -i, to: thisMonth) else { continue }
            let key = f.string(from: d)
            var collected = 0
            var total = -1
            for p in 1...maxPages {
                let (months, count) = try await debitRecords(month: key, pageIndex: p, pageSize: 30)
                if total < 0 { total = count }
                let got = months.reduce(0) { $0 + $1.details.count }
                out.append(contentsOf: months)
                collected += got
                if got == 0 || collected >= total { break }
            }
            if collected > 0 {
                LogStore.i("洗澡 \(key)：\(collected) 条（total \(total)）")
            }
        }
        LogStore.i("洗澡记录合计：\(out.count) 组，\(out.reduce(0) { $0 + $1.details.count }) 条")
        return BathApi.normalize(out)
    }

    /// 按月份合并、月内按时间倒序、跨页按 transactionId 去重，总额缺失时用明细累加
    static func normalize(_ months: [BathMonth]) -> [BathMonth] {
        var seen = Set<String>()
        var acc: [String: (total: Int, details: [BathDetail])] = [:]
        for m in months {
            var slot = acc[m.month] ?? (0, [])
            if m.totalAmount != 0 { slot.total = m.totalAmount }
            for d in m.details {
                let key = d.transactionId.isEmpty
                    ? "\(d.accTime)|\(d.deviceCode)|\(d.usedAmount)" : d.transactionId
                if seen.insert(key).inserted { slot.details.append(d) }
            }
            acc[m.month] = slot
        }
        return acc.keys.sorted(by: >).map { k in
            let v = acc[k]!
            let details = v.details.sorted { $0.accTime > $1.accTime }
            let total = v.total != 0 ? v.total : details.reduce(0) { $0 + $1.usedAmount }
            return BathMonth(month: k, totalAmount: total, details: details)
        }
    }

    func todayRecords() async throws -> [JO] {
        _ = try await ensureJwt()
        let r = try await http.get(Const.ykt + "/api/v1/app/base-bath-room/todayRecord", headers: headers())
        let j = JO.parse(r.body) ?? JO(nil)
        return j.arr("data")
    }
}
