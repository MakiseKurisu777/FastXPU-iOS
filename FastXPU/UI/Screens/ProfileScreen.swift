import SwiftUI

/// 我的：账号信息 + 退出登录。
/// 门户没有可用的改密接口，所以这里不做改密。
struct ProfileScreen: View {
    @ObservedObject var vm: AppViewModel
    @Environment(\.pal) private var pal
    @State private var confirmLogout = false

    private var version: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        return "\(v) (build \(b))"
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                SectionCard {
                    CardTitle(text: "账号")
                    Spacer().frame(height: 10)
                    switch vm.portalUser {
                    case .ok(let u):
                        InfoGrid(pairs: [
                            ("学号", u.account.isEmpty ? vm.account : u.account),
                            ("姓名", u.name),
                            ("院系", u.dept),
                            ("身份", u.type),
                            ("手机", u.phone),
                            ("性别", u.sex),
                        ])
                    case .idle, .loading:
                        Loading().frame(height: 90)
                    case .err(let m):
                        Text(m).font(.system(size: 13)).foregroundStyle(pal.bad)
                        Spacer().frame(height: 8)
                        GhostButton("重试") { vm.loadPortalUser() }
                    }
                }

                SectionCard {
                    CardTitle(text: "关于")
                    Spacer().frame(height: 6)
                    Row2(label: "版本", value: version)
                }

                SectionCard {
                    Button { confirmLogout = true } label: {
                        Text("退出登录")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(pal.bad)
                            .frame(maxWidth: .infinity)
                            .frame(height: 48)
                            .contentShape(Rectangle())
                    }
                    .pressable()
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 20)
        }
        .background(pal.bg.ignoresSafeArea())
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
