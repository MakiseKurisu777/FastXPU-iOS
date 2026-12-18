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

struct TradeHistory: Codable {
    let rows: [Trade]
    let isComplete: Bool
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

    private var portalAt: String
    private let rememberedAccount: String?
    private let http = Http(cardMetrics: true)
    private var cardSession: CardSession?
    /// 单飞：并发请求共用同一次登录，避免 N 个加载各走一遍 SSO
    private var tokenTask: Task<CardSession, Error>?

    init(portalAt: String, rememberedAccount: String? = nil, restored: CardSession? = nil) {
        self.portalAt = portalAt
        self.rememberedAccount = rememberedAccount
        cardSession = restored
    }

    func updatePortalSession(_ token: String) { portalAt = token }

    func discardCredential() {
        cardSession = nil
        http.cookies.clear()
        if let rememberedAccount { CardSessionStore.remove(account: rememberedAccount) }
    }

    private func ensureToken(replacing rejectedToken: String? = nil) async throws -> String {
        if let session = cardSession {
            let expired = session.expiresAt.map { $0.timeIntervalSinceNow <= 0 } ?? false
            if session.accessToken != rejectedToken, !expired { return session.accessToken }
            cardSession = nil
            http.cookies.clear()
            if let rememberedAccount { CardSessionStore.remove(account: rememberedAccount) }
        }
        if let tokenTask { return try await tokenTask.value.accessToken }
        guard !portalAt.isEmpty else { throw XpuError("正在重新登录校园账号") }
        let task = Task {
            let fresh = try await self.fetchToken()
            try Task.checkCancellation()
            self.cardSession = fresh
            if let account = self.rememberedAccount { CardSessionStore.save(fresh, account: account) }
            return fresh
        }
        tokenTask = task
        defer { tokenTask = nil }
        return try await task.value.accessToken
    }

    private func fetchToken() async throws -> CardSession {
        let started = ContinuousClock.now
        let entry = "\(Const.ykt)/server/auth/host/open?host=31&org=2&mer=0&app=campusCode"
        let host = URL(string: Const.ykt)?.host
        var skippedLanding = false
        // 官方入口在 302 已带回 tid；原生只需用 tid 换会话，无需下载页面。
        let finalUrl = try await Portal.sso(portalAt, entry: entry, target: http) { url in
            guard url.scheme == "https", url.host == host, url.path.isEmpty || url.path == "/" else { return false }
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
            skippedLanding = query?.first(where: { $0.name == "singleAppId" })?.value == "campusCode"
                && query?.contains(where: { $0.name == "tid" && !($0.value ?? "").isEmpty }) == true
            return skippedLanding
        }
        if let access = try await exchangeTicket(at: finalUrl) {
            LogStore.i("一卡通会话就绪：\(started.duration(to: .now))")
            return access
        }
        // 服务器若要求完整落地，重新走常规 SSO 后再换票。
        guard skippedLanding else { throw XpuError("学校未签发一卡通会话") }
        http.cookies.clear()
        let landed = try await Portal.sso(portalAt, entry: entry, target: http)
        guard let access = try await exchangeTicket(at: landed) else { throw XpuError("学校未签发一卡通会话") }
        LogStore.i("一卡通会话就绪（常规落地）：\(started.duration(to: .now))")
        return access
    }

    func cancelAuthentication() { tokenTask?.cancel() }

    private func exchangeTicket(at finalURL: String) async throws -> CardSession? {
        let query = URLComponents(string: finalURL)?.queryItems
        guard let tid = query?.first(where: { $0.name == "tid" })?.value, !tid.isEmpty else {
            throw XpuError("学校未返回一卡通业务票据")
        }
        let issuedAt = Date()
        let r = try await http.postJson(
            "\(Const.yktApi)/auth/getToken",
            json: JO.stringify(["tid": tid]),
            headers: ["V8-Language": "zh-CN", "Referer": Const.ykt, "Origin": Const.ykt]
        )
        let j = JO.parse(r.body) ?? JO(nil)
        let rd = j.objOrNil("resultData") ?? j.objOrNil("data")
        guard let rd, !rd.str("accessToken").isEmpty else { return nil }
        // 学校付款页把 accessTokenExpire 按秒使用。缺少时限时仅复用本次进程的会话。
        let duration = rd.dbl("accessTokenExpire")
        let expiry = duration.isFinite && duration > 0 ? issuedAt.addingTimeInterval(duration) : nil
        return CardSession(accessToken: rd.str("accessToken"), expiresAt: expiry)
    }

    private func headers(token: String) -> [String: String] {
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
        let r = try await postWithSession(path, payload: payload)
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
        var response = JO.parse(body)
        if let encrypted = response, !encrypted.has("success"), encrypted.has("data"),
           let decoded = JO.parse(Crypto.sm4DecryptBase64(encrypted.str("data"))) {
            response = decoded
        }
        let code = response?.int("code")
        if let response, !response.bool("success"), CardSync.authFailure(response.str("message")) { return true }
        return body.isEmpty || code == 401 || code == 403
    }

    private func postWithSession(_ path: String, payload: [String: Any]) async throws -> Resp {
        let used = try await ensureToken()
        let url = Const.yktApi + path
        let body = JO.stringify(payload)
        let timeout: TimeInterval? = path == "/virtualCard/qrcodeOnline" ? 8 : nil
        let first = try await http.postJson(url, json: body, headers: headers(token: used), retries: 1, timeout: timeout)
        guard Self.sessionExpired(first) else { return first }
        LogStore.w("一卡通 \(path) -> HTTP \(first.code) 会话失效，重登后重试")
        let renewed = try await ensureToken(replacing: used)
        return try await http.postJson(url, json: body, headers: headers(token: renewed), retries: 1, timeout: timeout)
    }

    private func postArray(_ path: String, payload: [String: Any] = [:]) async throws -> [JO] {
        let r = try await postWithSession(path, payload: payload)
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
        let code = o.str("qrcode").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !code.isEmpty else { throw XpuError("一卡通没有返回付款码，请重试") }
        return PayCode(qrcode: code, balance: o.str("balance"),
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
    func trades(from: String, to: String, maxMonths: Int = 6) async throws -> TradeHistory {
        let segments = Self.monthSegments(from: from, to: to, maxMonths: maxMonths)
        var rows: [Trade] = []
        var seen = Set<String>()
        var complete = !segments.isEmpty
        var received = false
        for segment in segments.reversed() {
            try Task.checkCancellation()
            do {
                let month = try await monthPage(segment.from, segment.to)
                received = true
                complete = complete && month.isComplete
                for entry in month.rows where seen.insert(entry.journo + "|" + entry.date + "|" + entry.amt).inserted {
                    rows.append(entry)
                }
            } catch {
                try Task.checkCancellation()
                complete = false
                LogStore.w("流水 \(segment.label) 加载失败：\(error.localizedDescription)")
            }
        }
        if !received {
            // 旧接口固定返回最多约一页，可用于浏览流水，但不能保证覆盖请求范围。
            let old = try await postArray("/user/tradeList", payload: [
                "fromDate": from, "toDate": to, "tradeType": "1,2,3",
            ])
            return TradeHistory(rows: old.map(Self.parseTrade), isComplete: false)
        }
        return TradeHistory(rows: rows.sorted { $0.date > $1.date }, isComplete: complete)
    }

    private func monthPage(_ from: String, _ to: String) async throws -> TradeHistory {
        let bill = try? await billPage(from, to)
        try Task.checkCancellation()
        if let bill, !bill.rows.isEmpty, bill.isComplete { return bill }

        let flow = try? await flowPage(from, to)
        try Task.checkCancellation()
        if let flow, !flow.rows.isEmpty, flow.isComplete { return flow }
        if let bill, !bill.rows.isEmpty { return bill }
        if let flow, !flow.rows.isEmpty { return flow }
        if let bill, bill.isComplete { return bill }
        if let flow { return flow }
        throw XpuError("学校未返回可用的消费流水")
    }

    /// 流水页从第 0 页开始。没有下一页后，才把这一段当作完整记录。
    private func flowPage(_ from: String, _ to: String, maxPages: Int = 10) async throws -> TradeHistory {
        var rows: [Trade] = []
        for page in 0..<maxPages {
            let response = try await rawPost("/user/systemMTradeListByPage", payload: [
                "pageSize": "30", "tradeType": "11", "fromDate": from, "toDate": to, "pageNo": "\(page)",
            ])
            guard 200..<300 ~= response.code, let pageRows = Self.rows(response.body) else {
                throw XpuError("学校消费流水加载失败")
            }
            rows.append(contentsOf: pageRows.map(Self.parseTrade))
            if pageRows.count < 30 {
                return TradeHistory(rows: rows, isComplete: true)
            }
        }
        return TradeHistory(rows: rows, isComplete: false)
    }

    /// 账单页带总页数，交易类型 -1 包含入账与扣款。
    private func billPage(_ from: String, _ to: String, maxPages: Int = 20) async throws -> TradeHistory {
        var rows: [Trade] = []
        for page in 0..<maxPages {
            let response = try await rawPost("/bllt/queryCardSelfTradeList", payload: [
                "starttime": from, "endtime": to, "tradetype": "-1", "pageNumber": "\(page)", "pageSize": "20",
            ])
            guard 200..<300 ~= response.code, let payload = Self.payload(response.body),
                  payload.has("rows") || payload.has("list") else {
                throw XpuError("学校消费账单加载失败")
            }
            let pageRows = payload.has("rows") ? payload.arr("rows") : payload.arr("list")
            rows.append(contentsOf: pageRows.compactMap(Self.parseBillRow))
            let total = payload.int("totalpage")
            if pageRows.isEmpty || (total > 0 ? page + 1 >= total : pageRows.count < 20) {
                return TradeHistory(rows: rows, isComplete: true)
            }
        }
        return TradeHistory(rows: rows, isComplete: false)
    }

    private func rawPost(_ path: String, payload: [String: Any]) async throws -> Resp {
        try await postWithSession(path, payload: payload)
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
        return Trade(summary: o.str("tradename").isEmpty ? name : o.str("tradename"), merchantName: name, date: date,
                     amt: yuan, journo: "\(date)|\(name)|\(rawAmt)")
    }

    /// 把 [from, to] 切成自然月，最多 maxMonths 段（官方只提供近 6 个月）
    static func monthSegments(from: String, to: String, maxMonths: Int) -> [(label: String, from: String, to: String)] {
        let end = CampusDate.parseDay(to) ?? .now
        let start = CampusDate.parseDay(from) ?? end
        let cal = CampusDate.calendar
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
            let s0 = max(CampusDate.key(mStart), from)
            let e0 = min(CampusDate.key(mEnd), to)
            months.append((label, s0, e0))
            cur = next
        }
        if months.count > maxMonths { months = Array(months.suffix(maxMonths)) }
        return months.map { (label: $0.0, from: $0.1, to: $0.2) }
    }

    /// 与账单页共用日期、金额单位和分页规则。只读第一页。
    func latestTrades() async throws -> [Trade] {
        let day = CampusDate.key(.now)
        if let bill = try? await billPage(day, day, maxPages: 1), !bill.rows.isEmpty {
            return bill.rows
        }
        try Task.checkCancellation()
        return try await flowPage(day, day, maxPages: 1).rows
    }

    func latestRecharges(since date: Date) async throws -> [Trade] {
        let rows = try await postArray("/user/tradeList", payload: [
            "fromDate": CampusDate.key(date), "toDate": CampusDate.key(.now), "tradeType": "2",
        ])
        return rows.map(Self.parseTrade)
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
