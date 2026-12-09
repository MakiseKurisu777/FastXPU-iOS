import Foundation

/// 一卡通充值。
///
/// 官方充值页的正确入口：走一遍**全新**的 SSO（app=recharge），把落地 URL 原样交给 WebView。
///
/// 官方流程：落地 URL 带 `tid` + `singleAppId=recharge`，H5 自己用 tid 调 `/auth/getToken`
/// 换 accessToken、存进 storage，再按 `pathMap[singleAppId]` 跳到充值页。
/// 所以 tid 必须留给 H5 用，这里不能自己先换掉。
///
/// 实测（2026-12-07）：/recharge/pay 对第三方客户端一律返回 HTTP 401 空响应，
/// 换 app token、换 Content-Type、改 timestamp 类型、改 returnUrl 都不行，
/// 官方 H5 能正常下单说明是服务端针对非官方环境的限制。所以不做原生下单，只把用户带去官方页。
@MainActor
final class RechargeApi {

    private let portalAt: String

    init(portalAt: String) { self.portalAt = portalAt }

    /// 返回（官方充值页入口 URL，SSO 落地的 cookie 列表）
    func officialEntry() async throws -> (String, [(String, String)]) {
        let fresh = Http()
        let entry = "\(Const.ykt)/server/auth/host/open?host=31&org=2&mer=0&app=recharge"
        let finalUrl = try await Portal.sso(portalAt, entry: entry, target: fresh)
        return (finalUrl, fresh.cookies.all().map { ($0.name, $0.value) })
    }
}
