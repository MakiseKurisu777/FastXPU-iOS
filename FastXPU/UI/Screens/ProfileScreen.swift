import SwiftUI

/// 我的：账号信息 + 退出登录。
/// 门户没有可用的改密接口，所以这里不做改密。
struct ProfileScreen: View {
    @ObservedObject var vm: AppViewModel
    @State private var confirmLogout = false

    private var version: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        return "\(v) (build \(b))"
    }

    var body: some View {
        List {
            Section("账号") {
                switch vm.portalUser {
                case .ok(let user):
                    LabeledContent("学号", value: user.account.isEmpty ? vm.account : user.account)
                    LabeledContent("姓名", value: user.name)
                    LabeledContent("院系", value: user.dept)
                    LabeledContent("身份", value: user.type)
                    LabeledContent("手机", value: user.phone)
                    LabeledContent("性别", value: user.sex)
                case .idle, .loading:
                    ProgressView("正在读取账号…")
                case .err(let message):
                    Text(message).font(.footnote).foregroundStyle(.secondary)
                    Button("重试") { vm.loadPortalUser() }
                }
            }

            Section("关于") {
                LabeledContent("版本", value: version)
            }

            Section {
                Button("退出登录", role: .destructive) { confirmLogout = true }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("我的")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { vm.loadPortalUser() }
        .confirmationDialog("退出登录", isPresented: $confirmLogout, titleVisibility: .visible) {
            Button("退出登录", role: .destructive) { vm.logout() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("退出后需要重新输入学号和统一认证密码")
        }
    }
}
