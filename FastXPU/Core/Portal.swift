import Foundation
import Combine

/// 全局串行闸门。
/// webvpn 同一账号只允许一个会话，并发 SSO 会互相踢（日志里 `login?logoutByOther=true`），必须排队。
final class AsyncMutex {
    private var locked = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func lock() async {
        if !locked { locked = true; return }
        await withCheckedContinuation { c in waiters.append(c) }
    }

    func unlock() {
        if waiters.isEmpty { locked = false } else { waiters.removeFirst().resume() }
    }

    func withLock<T>(_ body: () async throws -> T) async rethrows -> T {
        await lock()
        defer { unlock() }
        return try await body()
    }
}

/// SSO 阶段提示，UI 拿来做进度显示
@MainActor
final class StageBus: ObservableObject {
    static let shared = StageBus()
    @Published var text: String = ""
    private init() {}
}

/// 门户统一认证 + 通用 SSO。
///
/// 流程：OAuth2 密码模式拿 access_token -> 换一次性 ticket -> 逐跳跟随 302 到 /auth2/login
/// -> 把 ticket POST 到该 login URL -> 跟随剩余跳转，落地页即目标系统，cookie 落在 target 的 jar 里。
/// 已验证适用于 yktyd / jwglxt / wzxy / xpuxg / dr。
@MainActor
enum Portal {

    static let plain = Http()
    private static let ssoLock = AsyncMutex()

    nonisolated static func hostOf(_ u: String) -> String {
        URL(string: u)?.host ?? ""
    }

    static func login(user: String, pwd: String) async throws -> String {
        let basic = Data("\(Const.clientId):\(Const.clientSecret)".utf8).base64EncodedString()
        var form = "grant_type=password"
        form += "&username=" + urlEnc(Crypto.sm4EncryptBase64(user))
        form += "&password=" + urlEnc(Crypto.sm4EncryptBase64(pwd))
        form += "&schoolCode=" + Const.schoolCode
        form += "&scope=user"
        let r = try await plain.postForm(
            "\(Const.portal)/auth2/oauth/token", form: form,
            headers: ["Authorization": "Basic \(basic)", "Accept": "application/json"]
        )
        let j = JO.parse(r.body) ?? JO(nil)
        let token = j.str("access_token")
        guard !token.isEmpty else {
            let message = j.str("message").trimmingCharacters(in: .whitespacesAndNewlines)
            if !message.isEmpty, message.count <= 100, !message.contains("<") {
                throw XpuError("登录失败：\(message)")
            }
            throw XpuError("统一认证未返回有效登录信息，请稍后重试")
        }
        return token
    }

    static func ticket(_ at: String) async throws -> String {
        let r = try await plain.postEmpty(
            "\(Const.portal)/auth2/api/v1/app-login-ticket",
            headers: ["Authorization": "Bearer \(at)"]
        )
        let j = JO.parse(r.body) ?? JO(nil)
        let tk = j.obj("data").str("ticket")
        guard !tk.isEmpty else {
            throw XpuError("取 ticket 失败: \(String(r.body.prefix(300)))")
        }
        return tk
    }

    /// 走 SSO 进入 entry，cookie 写入 target。返回最终落地 URL。
    static func sso(_ at: String, entry: String, target: Http,
                    stopAtRedirect: ((URL) -> Bool)? = nil) async throws -> String {
        await ssoLock.lock()
        defer { ssoLock.unlock() }
        try Task.checkCancellation()

        let hop = Http(jar: target.cookies, followRedirects: false)
        let hdr = ["Referer": Const.portal, "User-Agent": Const.ua]
        LogStore.i("SSO 开始: \(entry)")
        let name = hostOf(entry)

        var cur = entry
        var tickets = 0
        for i in 0..<40 {
            StageBus.shared.text = "正在进入 \(name)（第 \(i + 1) 跳）"
            // 校外走 webvpn 时链上会连着出现两轮门户授权：webvpn 自己那轮和目标系统自己那轮。
            // 每一轮都要各自 POST 一次一次性 ticket，只 POST 一次就会停在第二个 /auth2/login。
            let r: Resp
            if cur.contains("/auth2/login") {
                if tickets >= 4 {
                    throw XpuError("SSO 连续 \(tickets) 次 ticket 仍未落地，停在 \(String(cur.prefix(160)))")
                }
                tickets += 1
                let tk = try await ticket(at)
                LogStore.i("SSO 第 \(i) 跳 POST ticket -> \(String(cur.prefix(120)))")
                var h = hdr
                h["Origin"] = originOf(cur)
                r = try await hop.postForm(cur, form: "ticket=\(urlEnc(tk))", headers: h)
            } else {
                r = try await hop.get(cur, headers: hdr)
            }

            guard let loc = r.location(), !loc.isEmpty else {
                StageBus.shared.text = ""
                if cur.contains("/auth2/login") {
                    LogStore.w("SSO POST ticket 后没有跳转，停在登录页 \(String(cur.prefix(160)))")
                } else {
                    LogStore.i("SSO 完成: \(cur)（ticket x\(tickets)）")
                }
                return cur
            }
            WebVpn.learn(fromUrl: cur, location: loc)
            cur = resolve(cur, loc)
            if let url = URL(string: cur), stopAtRedirect?(url) == true {
                StageBus.shared.text = ""
                LogStore.i("SSO 已取得 \(name) 业务票据（ticket x\(tickets)）")
                return cur
            }
        }
        throw XpuError("SSO 跳数用尽，停在 \(String(cur.prefix(160)))")
    }

    /// POST ticket 时 Origin 要跟登录页自身同源，走 webvpn 代理时不能用门户域
    private static func originOf(_ u: String) -> String {
        guard let x = URL(string: u), let host = x.host else { return Const.portal }
        let port = x.port.map { ":\($0)" } ?? ""
        return "\(x.scheme ?? "https")://\(host)\(port)"
    }

    // MARK: - 年度考核测评（问卷填写）授权码

    nonisolated static let yearlyCid = "89239635-350b-45ff-8e08-fc931898f66a"
    nonisolated static let yearlyRu = "https://sz.xpu.edu.cn/wapAnnualReview"

    /// App 只要把 code 送到，H5 自己换 token，所以这里只做到「拿 code」。
    static func yearlyCode(_ at: String) async throws -> String {
        await ssoLock.lock()
        defer { ssoLock.unlock() }

        let hop = Http(jar: plain.cookies, followRedirects: false)
        let hdr = ["Referer": Const.portal, "User-Agent": Const.ua]
        let entry = "\(Const.portal)/auth2/oauth/authorize?response_type=code"
            + "&client_id=\(yearlyCid)&redirect_uri=\(urlEnc(yearlyRu))&scope=client"
        LogStore.i("年度测评授权开始")

        var cur = entry
        var loginUrl: String?
        for _ in 0..<20 {
            let r = try await hop.get(cur, headers: hdr)
            guard let loc = r.location() else { throw XpuError("年度测评授权中断: \(cur)") }
            cur = resolve(cur, loc)
            if cur.contains("/auth2/login") { loginUrl = cur; break }
        }
        guard let lu = loginUrl else {
            throw XpuError("年度测评未到达 auth2/login，停在 \(String(cur.prefix(160)))")
        }

        let tk = try await ticket(at)
        var h = hdr
        h["Origin"] = Const.portal
        let r = try await hop.postForm(lu, form: "ticket=\(urlEnc(tk))", headers: h)
        guard let l0 = r.location() else { throw XpuError("POST ticket 后无跳转") }
        var fin = resolve(lu, l0)

        for _ in 0..<20 {
            let rr = try await hop.get(fin, headers: hdr)
            let l = rr.location()
            let u = (l?.isEmpty == false) ? resolve(fin, l!) : fin
            if let m = match(u, "[?&]code=([^&]+)") {
                LogStore.i("年度测评拿到 code")
                return m
            }
            if l?.isEmpty != false { throw XpuError("年度测评未拿到 code，停在 \(fin)") }
            fin = u
        }
        throw XpuError("年度测评授权跳数用尽")
    }

    /// 取第一个正则分组
    nonisolated static func match(_ s: String, _ pattern: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: s, range: NSRange(s.startIndex..<s.endIndex, in: s)),
              let r = Range(m.range(at: 1), in: s) else { return nil }
        return String(s[r])
    }

    // MARK: - URL 工具

    /// 与 java.net.URLEncoder.encode 行为一致：空格转 +，只保留 A-Za-z0-9.-*_
    nonisolated static func urlEnc(_ s: String) -> String {
        var out = ""
        for b in Array(s.utf8) {
            if (b >= 0x41 && b <= 0x5A) || (b >= 0x61 && b <= 0x7A) || (b >= 0x30 && b <= 0x39)
                || b == 0x2D || b == 0x2E || b == 0x2A || b == 0x5F {
                out.append(Character(UnicodeScalar(b)))
            } else if b == 0x20 {
                out.append("+")
            } else {
                out += String(format: "%%%02X", b)
            }
        }
        return out
    }

    nonisolated static func resolve(_ base: String, _ link: String) -> String {
        if let b = URL(string: base), let u = URL(string: link, relativeTo: b) {
            return u.absoluteString
        }
        if let enc = link.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
           let b = URL(string: base), let u = URL(string: enc, relativeTo: b) {
            return u.absoluteString
        }
        return link
    }
}
