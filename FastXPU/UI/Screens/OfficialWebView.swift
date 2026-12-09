import SwiftUI

/// 年度考核测评（问卷填写）官方 H5。
/// App 已在门户走完 authorization_code 拿到 code，这里直接把带 code 的地址丢给 H5，
/// H5 自己换 token、进首页，不需要注入任何登录态。
struct YearlyScreen: View {
    let url: String
    let onClose: () -> Void
    @Environment(\.pal) private var pal
    @Environment(\.dismiss) private var dismiss
    @State private var loading = true
    @State private var slow = false
    @State private var token = 0

    var body: some View {
        ZStack {
            if let u = URL(string: url) {
                WebViewContainer(url: u, tag: "yearly", reloadToken: token, onFinish: { _ in
                    loading = false
                })
            }
            if loading {
                Color.white.ignoresSafeArea()
                Loading(text: "正在打开问卷…")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(pal.bg.ignoresSafeArea())
        .navigationTitle("问卷填写")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("重载") { token += 1; loading = true; slow = false }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("关闭") {
                    onClose()
                    dismiss()
                }
            }
        }
        .task {
            // 12 秒还没加载完：撤掉遮罩，让用户看到 WebView 实际内容（可能是报错页）
            try? await Task.sleep(nanoseconds: 12_000_000_000)
            if loading { loading = false; slow = true }
        }
        .overlay(alignment: .bottom) {
            if slow {
                Text("页面 12 秒没加载完。点右上「重载」再试一次")
                    .font(.system(size: 12)).foregroundStyle(pal.inkSub)
                    .padding(10)
                    .frame(maxWidth: .infinity)
                    .background(pal.surface)
            }
        }
    }
}

/// 通用官方页面容器：注入 SSO 落地 cookie 后打开官方页面。
/// 离返校、校园网自助系统（解绑设备）都用它。
struct OfficialPageScreen: View {
    let page: OfficialPage
    let title: String
    let referer: String
    let tag: String
    var loadingText: String = "正在打开官方页面…"
    @Environment(\.pal) private var pal
    @Environment(\.dismiss) private var dismiss
    @State private var loading = true
    @State private var slow = false
    @State private var token = 0

    var body: some View {
        ZStack {
            if let u = URL(string: page.url) {
                WebViewContainer(
                    url: u,
                    referer: referer,
                    cookies: page.cookies.map { (name: $0.0, value: $0.1) },
                    jwt: page.cloudWaterToken,
                    tag: tag,
                    reloadToken: token,
                    onFinish: { _ in loading = false }
                )
            }
            if loading {
                Color.white.ignoresSafeArea()
                Loading(text: loadingText)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(pal.bg.ignoresSafeArea())
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("重载") { token += 1; loading = true; slow = false }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("关闭") { dismiss() }
            }
        }
        .task {
            try? await Task.sleep(nanoseconds: 12_000_000_000)
            if loading { loading = false; slow = true }
        }
        .overlay(alignment: .bottom) {
            if slow {
                Text("页面 12 秒没加载完。点右上「重载」再试一次")
                    .font(.system(size: 12)).foregroundStyle(pal.inkSub)
                    .padding(10)
                    .frame(maxWidth: .infinity)
                    .background(pal.surface)
            }
        }
    }
}

/// 官方充值页 WebView。
/// 打开的是 SSO 落地 URL（带 tid + singleAppId=recharge），
/// 官方 H5 自己用 tid 调 `/auth/getToken` 换 accessToken，再按 `singleAppId` 跳到充值页。
struct OfficialWebView: View {
    let page: OfficialPage
    let onClose: () -> Void
    @Environment(\.pal) private var pal
    @Environment(\.dismiss) private var dismiss
    @State private var loading = true

    var body: some View {
        ZStack {
            if let u = URL(string: page.url) {
                WebViewContainer(
                    url: u,
                    referer: Const.ykt,
                    cookies: page.cookies.map { (name: $0.0, value: $0.1) },
                    jwt: page.cloudWaterToken,
                    tag: "recharge",
                    onFinish: { _ in
                        loading = false
                    }
                )
            }
            if loading {
                Color.white.ignoresSafeArea()
                Loading(text: "正在打开官方充值页…")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(pal.bg.ignoresSafeArea())
        .navigationTitle("官方充值页")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("关闭") {
                    onClose()
                    dismiss()
                }
            }
        }
    }
}
