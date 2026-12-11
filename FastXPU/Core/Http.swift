import Foundation

struct Resp {
    let code: Int
    let headers: [String: String]
    let body: String
    let finalUrl: String

    func location() -> String? {
        headers.first { $0.key.lowercased() == "location" }?.value
    }
}

struct Cookie {
    var name: String
    var value: String
    var domain: String
    var path: String
    var expires: Date?
    var secure: Bool
    var hostOnly: Bool
}

/// 内存 cookie 罐，语义对齐 Android 侧的 MemCookieJar（按域存、按 URL 匹配）。
final class CookieJar {

    private var store: [String: [Cookie]] = [:]
    private let lock = NSLock()

    // MARK: - 解析

    /// URLSession 会把多个 Set-Cookie 用 ", " 拼成一个头，这里按 cookie 边界切开
    /// （Expires 里的逗号要留着）。
    static func split(_ raw: String) -> [String] {
        var out: [String] = []
        var cur = ""
        for part in raw.components(separatedBy: ",") {
            let t = part.trimmingCharacters(in: .whitespaces)
            if cur.isEmpty { cur = part; continue }
            if let f = t.first, f.isNumber || f == ":" {
                cur += "," + part
            } else {
                out.append(cur)
                cur = part
            }
        }
        if !cur.isEmpty { out.append(cur) }
        return out
    }

    static func parse(_ line: String, url: URL) -> Cookie? {
        let parts = line.split(separator: ";", omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard let first = parts.first, let eq = first.firstIndex(of: "=") else { return nil }
        let name = String(first[first.startIndex..<eq])
        let value = String(first[first.index(after: eq)...])
        var c = Cookie(
            name: name,
            value: value,
            domain: (url.host ?? "").lowercased(),
            path: defaultPath(url),
            expires: nil,
            secure: false,
            hostOnly: true
        )
        for attr in parts.dropFirst() {
            let kv = attr.split(separator: "=", maxSplits: 1)
            let k = kv[0].trimmingCharacters(in: .whitespaces).lowercased()
            let v = kv.count > 1 ? String(kv[1]).trimmingCharacters(in: .whitespaces) : ""
            switch k {
            case "domain":
                var d = v.lowercased()
                if d.hasPrefix(".") { d.removeFirst() }
                if !d.isEmpty { c.domain = d; c.hostOnly = false }
            case "path":
                if v.hasPrefix("/") { c.path = v }
            case "expires":
                c.expires = parseDate(v)
            case "max-age":
                if let s = Int(v) { c.expires = Date().addingTimeInterval(TimeInterval(s)) }
            case "secure":
                c.secure = true
            default:
                break
            }
        }
        return c
    }

    private static func defaultPath(_ url: URL) -> String {
        let p = url.path
        guard !p.isEmpty, p != "/" else { return "/" }
        let dir = (p as NSString).deletingLastPathComponent
        return dir.isEmpty ? "/" : dir
    }

    private static func parseDate(_ s: String) -> Date? {
        for pattern in ["EEE, dd-MMM-yyyy HH:mm:ss zzz", "EEE, dd MMM yyyy HH:mm:ss zzz",
                        "EEE, dd MMM yyyy HH:mm:ss Z", "dd-MMM-yyyy HH:mm:ss zzz"] {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.timeZone = TimeZone(secondsFromGMT: 0)
            f.dateFormat = pattern
            if let d = f.date(from: s) { return d }
        }
        return nil
    }

    // MARK: - 存取

    func save(setCookieHeaders: [String], url: URL) {
        lock.lock(); defer { lock.unlock() }
        for line in setCookieHeaders {
            guard let c = CookieJar.parse(line, url: url), let host = url.host?.lowercased(),
                  host == c.domain || (!c.hostOnly && host.hasSuffix("." + c.domain)) else { continue }
            var list = store[c.domain] ?? []
            list.removeAll { $0.name == c.name && $0.domain == c.domain && $0.path == c.path }
            if c.expires.map({ $0 > Date() }) ?? true { list.append(c) }
            store[c.domain] = list
        }
    }

    func matching(_ url: URL) -> [Cookie] {
        lock.lock(); defer { lock.unlock() }
        guard let host = url.host?.lowercased() else { return [] }
        let path = url.path.isEmpty ? "/" : url.path
        let isHttps = url.scheme?.lowercased() == "https"
        var out: [Cookie] = []
        for (domain, list) in store {
            for c in list {
                if c.hostOnly {
                    if host != domain { continue }
                } else {
                    if !(host == domain || host.hasSuffix("." + domain)) { continue }
                }
                if c.secure && !isHttps { continue }
                if let e = c.expires, e <= Date() { continue }
                if path == c.path { out.append(c); continue }
                if path.hasPrefix(c.path) {
                    if c.path.hasSuffix("/") { out.append(c); continue }
                    if path.dropFirst(c.path.count).first == "/" { out.append(c); continue }
                }
            }
        }
        return out
    }

    func header(for url: URL) -> String? {
        let list = matching(url)
        guard !list.isEmpty else { return nil }
        return list.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
    }

    func all() -> [Cookie] {
        lock.lock(); defer { lock.unlock() }
        return store.values.flatMap { $0 }
    }

    func find(_ name: String) -> Cookie? {
        all().first { $0.name == name }
    }

    func clear() {
        lock.lock(); defer { lock.unlock() }
        store.removeAll()
    }
}

/// URLSession 不自动跟随重定向：SSO 要逐跳自己走。
private final class NoRedirectDelegate: NSObject, URLSessionTaskDelegate {
    let cardMetrics: Bool

    init(cardMetrics: Bool) { self.cardMetrics = cardMetrics }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    didFinishCollecting metrics: URLSessionTaskMetrics) {
        guard cardMetrics, let path = task.originalRequest?.url?.path,
              let step = metrics.transactionMetrics.last else { return }
        let label: String
        if path.hasSuffix("/virtualCard/qrcodeOnline") { label = "取码" }
        else if path.hasSuffix("/auth/getToken") { label = "换会话" }
        else { return }
        let route = step.isCellular ? "蜂窝" : "非蜂窝"
        let duration = Int(metrics.taskInterval.duration * 1000)
        let wait: Int
        if let sent = step.requestEndDate, let received = step.responseStartDate {
            wait = Int(received.timeIntervalSince(sent) * 1000)
        } else {
            wait = -1
        }
        LogStore.d("一卡通 \(label)：\(route)，请求 \(duration)ms，服务首字节等待 \(wait)ms，复用连接 \(step.isReusedConnection)")
    }
}

/// 每个子系统一个实例，互不共享 cookie
final class Http {

    let cookies: CookieJar
    private let followRedirects: Bool
    private let session: URLSession
    init(jar: CookieJar = CookieJar(), followRedirects: Bool = true, cardMetrics: Bool = false) {
        cookies = jar
        self.followRedirects = followRedirects
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 25
        cfg.timeoutIntervalForResource = 40
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.httpShouldSetCookies = false
        cfg.httpCookieAcceptPolicy = .never
        cfg.httpShouldUsePipelining = false
        cfg.urlCache = nil
        session = URLSession(configuration: cfg, delegate: NoRedirectDelegate(cardMetrics: cardMetrics), delegateQueue: nil)
    }

    private static let jsonType = "application/json;charset=UTF-8"
    private static let formType = "application/x-www-form-urlencoded; charset=UTF-8"

    func get(_ url: String, headers: [String: String] = [:]) async throws -> Resp {
        // GET 幂等，网络抖动（超时/连接断/TLS 握手失败）重试一次，教务那两次 -1200 就是这类
        try await exec(method: "GET", url: url, headers: headers, body: nil, contentType: nil, retries: 1)
    }

    func postJson(_ url: String, json: String, headers: [String: String] = [:],
                  retries: Int = 0, timeout: TimeInterval? = nil) async throws -> Resp {
        try await exec(method: "POST", url: url, headers: headers,
                       body: Data(json.utf8), contentType: Http.jsonType, retries: retries, timeout: timeout)
    }

    func postForm(_ url: String, form: String, headers: [String: String] = [:]) async throws -> Resp {
        try await exec(method: "POST", url: url, headers: headers,
                       body: Data(form.utf8), contentType: Http.formType)
    }

    func postEmpty(_ url: String, headers: [String: String] = [:]) async throws -> Resp {
        try await exec(method: "POST", url: url, headers: headers,
                       body: Data(), contentType: Http.formType)
    }

    private func exec(method: String, url: String, headers: [String: String],
                      body: Data?, contentType: String?, retries: Int = 0, timeout: TimeInterval? = nil) async throws -> Resp {
        var cur = WebVpn.rewrite(url)
        var m = method
        var b = body
        var ct = contentType
        var hops = 0

        while true {
            try Task.checkCancellation()
            guard let u = URL(string: cur) else { throw XpuError("非法 URL: \(cur)") }
            var req = URLRequest(url: u)
            if let timeout { req.timeoutInterval = timeout }
            req.httpMethod = m
            req.setValue(Const.ua, forHTTPHeaderField: "User-Agent")
            for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
            if let ct { req.setValue(ct, forHTTPHeaderField: "Content-Type") }
            if let ck = cookies.header(for: u) { req.setValue(ck, forHTTPHeaderField: "Cookie") }
            req.httpBody = b

            let t0 = Date()
            var data = Data()
            var resp: URLResponse
            var attempt = 0
            while true {
                do {
                    (data, resp) = try await session.data(for: req)
                    break
                } catch {
                    LogStore.httpFail(m, cur, Int(Date().timeIntervalSince(t0) * 1000), error)
                    if attempt < retries, Http.transient(error) {
                        attempt += 1
                        LogStore.w("网络抖动（\(Http.errCode(error))），重试 \(attempt)/\(retries): \(cur)")
                        try await Task.sleep(for: .milliseconds(600))
                        continue
                    }
                    throw error
                }
            }
            guard let hr = resp as? HTTPURLResponse else { throw XpuError("非 HTTP 响应: \(cur)") }

            var hdrs: [String: String] = [:]
            for (k, v) in hr.allHeaderFields {
                guard let kk = k as? String else { continue }
                let vv = String(describing: v)
                hdrs[kk] = vv
                if kk.lowercased() == "set-cookie" {
                    cookies.save(setCookieHeaders: CookieJar.split(vv), url: u)
                }
            }

            let r = Resp(code: hr.statusCode, headers: hdrs,
                         body: Http.decode(data, hr), finalUrl: cur)
            LogStore.http(m, cur, hr.statusCode, Int(Date().timeIntervalSince(t0) * 1000), r.location())

            if followRedirects, let loc = r.location(),
               [301, 302, 303, 307, 308].contains(hr.statusCode) {
                hops += 1
                if hops > 40 { throw XpuError("重定向跳数用尽，停在 \(cur)") }
                if [301, 302, 303].contains(hr.statusCode), m != "GET" {
                    m = "GET"; b = nil; ct = nil
                }
                cur = Portal.resolve(cur, loc)
                continue
            }
            return r
        }
    }

    /// 可重试的网络错误：超时、连接被断、DNS、TLS 握手失败（日志里教务那两次 -1200 就是握手失败）
    static func errCode(_ e: Error) -> Int { (e as NSError).code }

    static func transient(_ e: Error) -> Bool {
        let n = e as NSError
        guard n.domain == NSURLErrorDomain else { return false }
        return [-1001, -1003, -1004, -1005, -1009, -1015, -1200].contains(n.code)
    }

    /// 优先 UTF-8，教务/门户的老页面可能是 GB18030
    private static func decode(_ data: Data, _ hr: HTTPURLResponse) -> String {
        if let s = String(data: data, encoding: .utf8) { return s }
        let gb = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(0x0632))
        if let s = String(data: data, encoding: String.Encoding(rawValue: gb)) { return s }
        return String(decoding: data, as: UTF8.self)
    }
}
