import Foundation

struct PayCode {
    var qrcode: String
    var balance: String
    var idSerial: String
    var userName: String
}

struct CardUser {
    var userName: String
    var idSerial: String
    var balance: String
    var tel: String
    var positionName: String
    var departName: String
    var accStatusName: String
    var qrcodeStatusName: String
    var maxAmtQrcode: String
    var maxAmtTotalQrcode: String
    var effectDate: String
    var effectDay: Int
    var accNo: String
}

struct Trade: Equatable, Codable {
    var summary: String
    var merchantName: String
    var date: String
    var amt: String
    var journo: String
}

struct RechargeAmt {
    var id: String
    var amt: String
    var name: String
}

struct NoticeType {
    var typeCode: String
    var typeName: String
}

struct Notice {
    var id: String
    var title: String
    var typeName: String
    var content: String
    var department: String
    var publishAt: String
}

/// 一卡通（yktyd SPA）。鉴权头是裸 accessToken，不加 Bearer。
@MainActor
final class YktApi {

    private let portalAt: String
    private let http = Http()
    private var token: String = ""
    /// 单飞：并发请求共用同一次登录，避免 N 个加载各走一遍 SSO
    private var tokenTask: Task<String, Error>?

    init(portalAt: String) { self.portalAt = portalAt }

    /// 走 SSO 换一卡通 token。app 参数决定入口：campusCode 付款码 / tradeRecord 消费 / recharge 充值
    /// force 用于服务端会话失效时强制重登（清 token 和 target 的 cookie）
    func ensureToken(app: String = "campusCode", force: Bool = false) async throws -> String {
        if force {
            token = ""
            tokenTask = nil
            http.cookies.clear()
        }
        if !token.isEmpty { return token }
        if let t = tokenTask { return try await t.value }
        let task = Task { try await self.fetchToken(app: app) }
        tokenTask = task
        do {
            let v = try await task.value
            token = v
            tokenTask = nil
            return v
        } catch {
            tokenTask = nil
            throw error
        }
    }

    private func fetchToken(app: String) async throws -> String {
        let entry = "\(Const.ykt)/server/auth/host/open?host=31&org=2&mer=0&app=\(app)"
        let finalUrl = try await Portal.sso(portalAt, entry: entry, target: http)
        guard let tid = Portal.match(finalUrl, "[?&]tid=([^&]+)") else {
            throw XpuError("SSO 未拿到 tid: \(String(finalUrl.prefix(160)))")
        }
        let r = try await http.postJson(
            "\(Const.yktApi)/auth/getToken",
            json: JO.stringify(["tid": tid]),
            headers: ["V8-Language": "zh-CN", "Referer": Const.ykt, "Origin": Const.ykt]
        )
        let j = JO.parse(r.body) ?? JO(nil)
        let rd = j.objOrNil("resultData") ?? j.objOrNil("data")
        guard let rd, !rd.str("accessToken").isEmpty else {
            throw XpuError("未拿到一卡通 token: \(String(r.body.prefix(300)))")
        }
        return rd.str("accessToken")
    }

    private func headers() -> [String: String] {
        [
            "Authorization": token,
            "V8-Language": "zh-CN",
            "transactionId": "",
            "Referer": Const.ykt,
            "Origin": Const.ykt,
        ]
    }

    /// 统一 POST。响应没有 success 但有 data 时，data 是 base64 SM4 密文。
    private func post(_ path: String, payload: [String: Any] = [:]) async throws -> JO {
        var r = try await postOnce(path, payload: payload, forceLogin: false)
        if YktApi.sessionExpired(r) {
            LogStore.w("一卡通 \(path) -> HTTP \(r.code) 空 body/会话失效，重登后重试")
            r = try await postOnce(path, payload: payload, forceLogin: true)
        }
        if r.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw XpuError("空响应: \(path)")
        }
        var j = JO.parse(r.body) ?? JO(nil)
        if !j.has("success"), j.has("data") {
            let dec = Crypto.sm4DecryptBase64(j.str("data"))
            if let d = JO.parse(dec) { j = d }
        }
        if !j.bool("success") {
            let m = j.str("message")
            throw XpuError(m.isEmpty ? "一卡通请求失败: \(path)" : m)
        }
        return j.obj("resultData")
    }

    /// 401/403 或空 body：服务端会话已失效。App 在后台放两小时以上必现，靠这里自愈，不再要求杀进程。
    private static func sessionExpired(_ r: Resp) -> Bool {
        if r.code == 401 || r.code == 403 { return true }
        let body = r.body.trimmingCharacters(in: .whitespacesAndNewlines)
        return body.isEmpty || body.contains("\"code\":401") || body.contains("\"code\":403")
    }

    private func postOnce(_ path: String, payload: [String: Any], forceLogin: Bool) async throws -> Resp {
        _ = try await ensureToken(force: forceLogin)
        // 一卡通的 POST 全是只读查询，网络抖动重试一次没有副作用
        return try await http.postJson(Const.yktApi + path, json: JO.stringify(payload),
                                       headers: headers(), retries: 1)
    }

    private func postArray(_ path: String, payload: [String: Any] = [:]) async throws -> [JO] {
        var r = try await postOnce(path, payload: payload, forceLogin: false)
        if YktApi.sessionExpired(r) {
            LogStore.w("一卡通 \(path) -> HTTP \(r.code) 空 body/会话失效，重登后重试")
            r = try await postOnce(path, payload: payload, forceLogin: true)
        }
        var j = JO.parse(r.body) ?? JO(nil)
        if !j.has("success"), j.has("data") {
            let dec = Crypto.sm4DecryptBase64(j.str("data"))
            if let d = JO.parse(dec) { j = d }
        }
        if !j.bool("success") {
            let m = j.str("message")
            throw XpuError(m.isEmpty ? "请求失败: \(path)" : m)
        }
        let rd = j.obj("resultData")
        return rd.raw is [Any] ? rd.list : []
    }

    func payCode() async throws -> PayCode {
        let o = try await post("/virtualCard/qrcodeOnline")
        return PayCode(qrcode: o.str("qrcode"), balance: o.str("balance"),
                       idSerial: o.str("idSerial"), userName: o.str("userName"))
    }

    func user() async throws -> CardUser {
        let u = try await post("/user/info").obj("user")
        return CardUser(
            userName: u.str("username"),
            idSerial: u.str("idSerial"),
            balance: u.str("balance"),
            tel: u.str("tel"),
            positionName: u.str("positionName"),
            departName: u.str("departName"),
            accStatusName: u.str("accStatusName"),
            qrcodeStatusName: u.str("qrcodeStatusName"),
            maxAmtQrcode: u.str("maxAmtQrcode"),
            maxAmtTotalQrcode: u.str("maxAmtTotalQrcode"),
            effectDate: u.str("effectDate"),
            effectDay: u.int("effectDay"),
            accNo: u.str("accNo")
        )
    }

    /// 流水。官方流水页是「按自然月切片 + 月内分页」：pageSize=30、tradeType=11、pageNo 递增。
    /// 直接传长区间服务端只按 pageSize 截断（旧接口固定 30 条），所以这里必须按月查。
    func trades(from: String, to: String, maxMonths: Int = 6) async throws -> [Trade] {
        let segs = YktApi.monthSegments(from: from, to: to, maxMonths: maxMonths)
        var out: [Trade] = []
        var seen = Set<String>()
        var ok = 0
        for seg in segs {
            do {
                let list = try await monthPage(seg.from, seg.to)
                ok += 1
                for t in list where seen.insert(t.journo + "|" + t.date + "|" + t.amt).inserted {
                    out.append(t)
                }
                LogStore.i("流水 \(seg.label)：\(list.count) 条，累计 \(out.count)")
            } catch {
                LogStore.w("流水 \(seg.label) 失败: \(error.localizedDescription)")
            }
        }
        if ok == 0 {
            // 一个月都拿不到才回退老接口（固定 30 条）
            let arr = try await postArray("/user/tradeList", payload: [
                "fromDate": from, "toDate": to, "tradeType": "1,2,3",
            ])
            LogStore.w("分月流水全失败，回退 /user/tradeList：\(arr.count) 条")
            return arr.map { YktApi.parseTrade($0) }
        }
        return out.sorted { $0.date > $1.date }
    }

    /// 一个月内翻页：先走官方账单口径（有 totalpage，翻得干净），拿不到再走流水页口径
    private func monthPage(_ from: String, _ to: String, maxPages: Int = 10) async throws -> [Trade] {
        let billed = try await billPage(from, to)
        if !billed.isEmpty { return billed }
        return try await flowPage(from, to, maxPages: maxPages)
    }

    /// 流水页口径：pageSize=30、tradeType=11、pageNo 从 0 开始（官方就是 0）
    private func flowPage(_ from: String, _ to: String, maxPages: Int = 10) async throws -> [Trade] {
        var out: [Trade] = []
        for p in 0..<maxPages {
            let r = try await rawPost("/user/systemMTradeListByPage", payload: [
                "pageSize": "30", "tradeType": "11",
                "fromDate": from, "toDate": to, "pageNo": "\(p)",
            ])
            guard let rows = YktApi.rows(r.body) else {
                LogStore.w("流水页解析失败（\(from) pageNo \(p)）：\(r.body.prefix(300))")
                break
            }
            if rows.isEmpty {
                LogStore.w("流水页 \(from) pageNo \(p) 返回 0 条：\(r.body.prefix(300))")
                break
            }
            out.append(contentsOf: rows.map { YktApi.parseTrade($0) })
            if rows.count < 30 { break }
        }
        return out
    }

    /// 账单口径（mybill 交易页）：tradetype=-1 为全部，pageNumber 从 0 开始
    private func billPage(_ from: String, _ to: String, maxPages: Int = 20) async throws -> [Trade] {
        var out: [Trade] = []
        var totalPage = -1
        for p in 0..<maxPages {
            let r = try await rawPost("/bllt/queryCardSelfTradeList", payload: [
                "starttime": from, "endtime": to,
                "tradetype": "-1", "pageNumber": "\(p)", "pageSize": "20",
            ])
            guard let payload = YktApi.payload(r.body) else {
                LogStore.w("账单流水解析失败（\(from) 第 \(p) 页）：\(r.body.prefix(300))")
                break
            }
            if totalPage < 0 { totalPage = payload.int("totalpage") }
            let rows = payload.has("rows") ? payload.arr("rows") : payload.arr("list")
            if rows.isEmpty, p == 0 {
                LogStore.w("账单口径 \(from) 返回 0 条：\(r.body.prefix(300))")
            }
            out.append(contentsOf: rows.compactMap { YktApi.parseBillRow($0) })
            if rows.isEmpty || totalPage == 0 { break }
            if totalPage > 0, p >= totalPage - 1 { break }
        }
        if !out.isEmpty {
            LogStore.i("bllt 账单口径 \(from)~\(to)：\(out.count) 条（\(totalPage) 页）")
        }
        return out
    }

    private func rawPost(_ path: String, payload: [String: Any]) async throws -> Resp {
        var r = try await postOnce(path, payload: payload, forceLogin: false)
        if YktApi.sessionExpired(r) {
            r = try await postOnce(path, payload: payload, forceLogin: true)
        }
        return r
    }

    /// 兼容三种外壳：{resultData:{...}} / {data:{...}} / 裸对象
    private static func payload(_ body: String) -> JO? {
        guard let j = JO.parse(body) else { return nil }
        for k in ["resultData", "data", "result"] {
            let o = j.obj(k)
            if o.dict != nil { return o }
        }
        return j.dict != nil ? j : nil
    }

    private static func rows(_ body: String) -> [JO]? {
        guard let p = YktApi.payload(body) else { return nil }
        if p.has("list") { return p.arr("list") }
        if p.has("rows") { return p.arr("rows") }
        return nil
    }

    /// bllt 行：mername / txdate / txamt（分，负数表示消费）
    private static func parseBillRow(_ o: JO) -> Trade? {
        let name = o.str("mername").isEmpty ? o.str("tradename") : o.str("mername")
        let date = o.str("txdate")
        guard !date.isEmpty else { return nil }
        let rawAmt = o.str("txamt")
        let yuan: String
        if rawAmt.contains(".") {
            yuan = rawAmt
        } else if let fen = Int(rawAmt) {
            yuan = String(format: "%.2f", Double(fen) / 100)
        } else {
            yuan = rawAmt
        }
        return Trade(summary: name, merchantName: name, date: date,
                     amt: yuan, journo: "\(date)|\(name)|\(rawAmt)")
    }

    /// 把 [from, to] 切成自然月，最多 maxMonths 段（官方只提供近 6 个月）
    static func monthSegments(from: String, to: String, maxMonths: Int) -> [(label: String, from: String, to: String)] {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.timeZone = TimeZone(identifier: "Asia/Shanghai")
        let end = f.date(from: to) ?? Date()
        let start = f.date(from: from) ?? end
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        var months: [(String, String, String)] = []
        var cur = cal.date(from: cal.dateComponents([.year, .month], from: start)) ?? start
        let last = cal.date(from: cal.dateComponents([.year, .month], from: end)) ?? end
        while cur <= last {
            let comps = cal.dateComponents([.year, .month], from: cur)
            let label = String(format: "%04d-%02d", comps.year ?? 0, comps.month ?? 0)
            let mStart = cur
            let next = cal.date(byAdding: .month, value: 1, to: cur) ?? cur
            let mEnd = cal.date(byAdding: .day, value: -1, to: next) ?? next
            // 收口到用户选的区间内：ISO 日期串字典序即时间序
            let s0 = max(f.string(from: mStart), from)
            let e0 = min(f.string(from: mEnd), to)
            months.append((label, s0, e0))
            cur = next
        }
        if months.count > maxMonths { months = Array(months.suffix(maxMonths)) }
        return months.map { (label: $0.0, from: $0.1, to: $0.2) }
    }

    /// 付款/充值轮询用：只取当天第一页
    func latestTrades() async throws -> [Trade] {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        let d = f.string(from: Date())
        let o = try await post("/user/systemMTradeListByPage", payload: [
            "pageSize": "30", "tradeType": "11",
            "fromDate": d, "toDate": d, "pageNo": "1",
        ])
        return o.arr("list").map { YktApi.parseTrade($0) }
    }

    private static func parseTrade(_ o: JO) -> Trade {
        Trade(summary: o.str("summary"), merchantName: o.str("merchantName"),
              date: o.str("date"), amt: o.str("amt"), journo: o.str("journo"))
    }

    func tradeTypes() async throws -> [(String, String)] {
        try await postArray("/user/tradeListType").map { ($0.str("type"), $0.str("name")) }
    }

    func rechargeAmts() async throws -> [RechargeAmt] {
        try await post("/recharge/config").arr("amtGroupList").map { o in
            RechargeAmt(id: o.str("id"), amt: o.str("amt"), name: o.str("name"))
        }
    }

    func noticeTypes() async throws -> [NoticeType] {
        try await postArray("/home/noticeTypeList").map { o in
            NoticeType(typeCode: o.str("typeCode"), typeName: o.str("typeName"))
        }
    }

    func notices(type: String) async throws -> [Notice] {
        try await postArray("/home/noticeList", payload: ["type": type]).map { o in
            Notice(id: o.str("id"), title: o.str("title"), typeName: o.str("typeName"),
                   content: o.str("content"), department: o.str("department"),
                   publishAt: o.str("publishAt"))
        }
    }

    func noticeDetail(id: String) async throws -> Notice {
        let o = try await post("/home/notice", payload: ["id": id])
        return Notice(id: o.str("id"), title: o.str("title"), typeName: o.str("typeName"),
                      content: o.str("content"), department: o.str("department"),
                      publishAt: o.str("publishAt"))
    }

    /// 付款码自动刷新间隔（秒）
    func autoFlushSeconds() async throws -> Int {
        let s = try await post("/home/getAutoFlushQRTime").str("autoflushqrtime")
        return Int(s) ?? 60
    }
}
